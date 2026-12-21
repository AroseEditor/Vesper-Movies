#!/usr/bin/env python3
"""Tests of VyseTV's TV converter on real films, made here with FFmpeg's command line.

    python3 native/tvconv/test/run_tests.py <libvyse_tvconv.so> [work folder]

Needs ffmpeg and ffprobe (with libx264, libx265 and FFmpeg's own DTS and TrueHD encoders). The
films are served by a small HTTP server here (with Range, and a slow path that drips them out
like a torrent), and the library is driven through ctypes, as the app drives it through FFI.
Exits non-zero on the first failure, saying what failed.
"""

import ctypes
import hashlib
import http.server
import json
import os
import re
import shutil
import socketserver
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

LIB = Path(sys.argv[1]).resolve()
WORK = Path(sys.argv[2] if len(sys.argv) > 2 else "build/tvconv-test").resolve()
FIX = WORK / "fixtures"
FIX.mkdir(parents=True, exist_ok=True)

failures = 0


def check(cond, what):
    global failures
    if cond:
        print(f"  ok  {what}", flush=True)
    else:
        failures += 1
        print(f"  FAIL {what}", flush=True)
        if "lib" in globals():
            try:
                for line in call("vtc_log")["lines"][-80:]:
                    print("    vtc:", line, flush=True)
            except Exception as e:  # noqa: BLE001
                print("    (no converter log:", e, ")", flush=True)
        raise SystemExit(f"FAILED: {what}")


def sh(*cmd, capture=True):
    r = subprocess.run([str(c) for c in cmd], capture_output=capture, text=True)
    if r.returncode != 0:
        raise SystemExit(f"command failed: {' '.join(str(c) for c in cmd)}\n{r.stderr[-3000:]}")
    return r.stdout


SUB_LINES = 18


def srt(lang: str, n: int) -> str:
    out = []
    for i in range(n):
        s, e = i * 2 + 1, i * 2 + 2
        out.append(f"{i + 1}\n00:00:{s:02d},000 --> 00:00:{e:02d},500\n{lang} line {i + 1}\n")
    return "\n".join(out)


def ebml_size(data: bytes, at: int):
    """An EBML size field at [at]: (its value, its length in bytes)."""
    first = data[at]
    n = 1
    while n <= 8 and not first & (0x80 >> (n - 1)):
        n += 1
    v = first & (0xFF >> n)
    for i in range(1, n):
        v = v << 8 | data[at + i]
    return v, n


def strip_cues(src: Path, dst: Path):
    data = bytearray(src.read_bytes())
    at = data.rfind(bytes([0x1C, 0x53, 0xBB, 0x6B]))
    if at < 0:
        raise SystemExit("no Cues to take out")
    size, n = ebml_size(data, at + 4)
    if at + 4 + n + size != len(data):
        raise SystemExit("the Cues aren't the file's last element")
    data[at] = 0xEC
    v = size + 3
    if v >= (1 << (7 * n)) - 1:
        raise SystemExit("can't size the Void")
    field = (1 << (7 * n)) | v
    data[at + 1:at + 1 + n] = field.to_bytes(n, "big")
    dst.write_bytes(bytes(data))


PGS_LINES = 6
PGS_W, PGS_H = 200, 40


def pgs_sup(path: Path):
    """A Blu-ray subtitle stream (.sup), written byte by byte: [PGS_LINES] pictures, each a
    white box of PGS_W x PGS_H on a 1920x1080 frame, shown at 3i+1 s and cleared at 3i+2.5 s."""

    def seg(pts_ms: int, kind: int, data: bytes) -> bytes:
        pts = pts_ms * 90
        return b"PG" + pts.to_bytes(4, "big") + pts.to_bytes(4, "big") + bytes([kind]) + len(data).to_bytes(2, "big") + data

    def pcs(n: int, objects: int, state: int) -> bytes:
        d = (1920).to_bytes(2, "big") + (1080).to_bytes(2, "big") + bytes([0x10]) + n.to_bytes(2, "big") + bytes([state, 0, 0, objects])
        if objects:
            d += (0).to_bytes(2, "big") + bytes([0, 0]) + (860).to_bytes(2, "big") + (980).to_bytes(2, "big")
        return d

    wds = bytes([1, 0]) + (860).to_bytes(2, "big") + (980).to_bytes(2, "big") + PGS_W.to_bytes(2, "big") + PGS_H.to_bytes(2, "big")
    pds = bytes([0, 0, 1, 235, 128, 128, 255])
    row = bytes([0, 0xC0 | (PGS_W >> 8), PGS_W & 0xFF, 1, 0, 0])
    rle = row * PGS_H
    obj = PGS_W.to_bytes(2, "big") + PGS_H.to_bytes(2, "big") + rle
    ods = (0).to_bytes(2, "big") + bytes([0, 0xC0]) + len(obj).to_bytes(3, "big") + obj
    out = b""
    for i in range(PGS_LINES):
        on, off = (3 * i + 1) * 1000, (3 * i + 1) * 1000 + 1500
        out += seg(on, 0x16, pcs(2 * i, 1, 0x80)) + seg(on, 0x17, wds) + seg(on, 0x14, pds) + seg(on, 0x15, ods) + seg(on, 0x80, b"")
        out += seg(off, 0x16, pcs(2 * i + 1, 0, 0x00)) + seg(off, 0x17, wds) + seg(off, 0x80, b"")
    path.write_bytes(out)


def png_pixels(data: bytes):
    """(width, height, rows of RGBA bytes) of an 8-bit RGBA PNG with no filters, as the
    converter writes them; raises on anything else."""
    import zlib

    assert data[:8] == bytes([137, 80, 78, 71, 13, 10, 26, 10]), "not a PNG"
    at, idat, w, h = 8, b"", 0, 0
    while at < len(data):
        n = int.from_bytes(data[at:at + 4], "big")
        kind = data[at + 4:at + 8]
        body = data[at + 8:at + 8 + n]
        crc = int.from_bytes(data[at + 8 + n:at + 12 + n], "big")
        assert zlib.crc32(kind + body) == crc, f"{kind} CRC"
        if kind == b"IHDR":
            w, h = int.from_bytes(body[0:4], "big"), int.from_bytes(body[4:8], "big")
            assert body[8] == 8 and body[9] == 6, "not 8-bit RGBA"
        elif kind == b"IDAT":
            idat += body
        at += 12 + n
    raw = zlib.decompress(idat)
    stride = w * 4 + 1
    assert len(raw) == stride * h, "rows"
    rows = []
    for y in range(h):
        assert raw[y * stride] == 0, "a filter"
        rows.append(raw[y * stride + 1:(y + 1) * stride])
    return w, h, rows


def make_fixtures():
    if (FIX / "done").exists():
        return
    print("making the films", flush=True)
    langs = []
    for i in range(35):
        lang = f"l{i:02d}"
        (FIX / f"{lang}.srt").write_text(srt(lang, SUB_LINES))
        langs.append(lang)
    ass = FIX / "styled.ass"
    sh("ffmpeg", "-y", "-v", "error", "-i", FIX / "l00.srt", ass)
    cmd = ["ffmpeg", "-y", "-v", "error",
           "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=24:duration=40",
           "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=40"]
    for l in langs:
        cmd += ["-i", FIX / f"{l}.srt"]
    cmd += ["-i", ass, "-map", "0:v", "-map", "1:a"]
    for i in range(len(langs) + 1):
        cmd += ["-map", f"{i + 2}:s"]
    cmd += ["-c:v", "libx264", "-preset", "veryfast", "-g", "48", "-bf", "2",
            "-filter:a", "pan=5.1|c0=c0|c1=c0|c2=c0|c3=c0|c4=c0|c5=c0", "-c:a", "dca", "-strict", "-2", "-ar", "48000"]
    for i, l in enumerate(langs):
        cmd += [f"-metadata:s:s:{i}", f"language={l}"]
    cmd += ["-c:s", "srt", "-c:s:35", "ass", FIX / "h264_dts.mkv"]
    sh(*cmd)
    sh("ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=24:duration=30",
       "-f", "lavfi", "-i", "sine=frequency=330:sample_rate=48000:duration=30",
       "-c:v", "libx265", "-preset", "ultrafast", "-pix_fmt", "yuv420p10le", "-x265-params", "keyint=48:bframes=3:log-level=error",
       "-filter:a", "pan=5.1|c0=c0|c1=c0|c2=c0|c3=c0|c4=c0|c5=c0", "-c:a", "truehd", "-strict", "-2",
       FIX / "hevc10_truehd.mkv")
    sh("ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=25:duration=30",
       "-f", "lavfi", "-i", "sine=frequency=550:sample_rate=44100:duration=30",
       "-c:v", "libx264", "-preset", "veryfast", "-g", "50", "-c:a", "aac", "-b:a", "128k", FIX / "h264_aac_moovend.mp4")
    sh("ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30:duration=20",
       "-f", "lavfi", "-i", "sine=frequency=660:sample_rate=44100:duration=20",
       "-c:v", "libx264", "-preset", "veryfast", "-g", "60", "-ac", "2", "-c:a", "flac", FIX / "h264_flac.mkv")
    sh("ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24:duration=20",
       "-f", "lavfi", "-i", "sine=frequency=770:sample_rate=48000:duration=20",
       "-c:v", "libx264", "-preset", "veryfast", "-g", "48",
       "-filter:a", "pan=5.1|c0=c0|c1=c0|c2=c0|c3=c0|c4=c0|c5=c0", "-c:a", "eac3", FIX / "h264_eac3.mkv")
    sh("ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24:duration=30",
       "-f", "lavfi", "-i", "sine=frequency=880:sample_rate=48000:duration=30",
       "-c:v", "libx264", "-preset", "veryfast", "-g", "48", "-c:a", "aac", FIX / "withcues.mkv")
    strip_cues(FIX / "withcues.mkv", FIX / "nocues.mkv")
    pgs_sup(FIX / "lines.sup")
    (FIX / "l01short.srt").write_text(srt("l01", 9))
    sh("ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=24:duration=20",
       "-f", "lavfi", "-i", "sine=frequency=990:sample_rate=48000:duration=20",
       "-i", FIX / "lines.sup", "-i", FIX / "l01short.srt",
       "-map", "0:v", "-map", "1:a", "-map", "2:s", "-map", "3:s",
       "-copyts",
       "-c:v", "libx264", "-preset", "ultrafast", "-g", "48", "-c:a", "aac", "-c:s:0", "copy", "-c:s:1", "srt",
       FIX / "h264_pgs.mkv")
    (FIX / "done").write_text("ok")


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def do_GET(self):
        slow = self.path.startswith("/slow/")
        name = self.path.split("?")[0].rsplit("/", 1)[-1]
        p = FIX / name
        if not p.exists():
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        size = p.stat().st_size
        start, end = 0, size - 1
        m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if m:
            start = int(m.group(1))
            if m.group(2):
                end = min(int(m.group(2)), size - 1)
            if start >= size:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        else:
            self.send_response(200)
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Content-Type", "application/octet-stream")
        self.end_headers()
        with open(p, "rb") as f:
            f.seek(start)
            left = end - start + 1
            try:
                while left > 0:
                    chunk = f.read(min(65536, left))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    left -= len(chunk)
                    if slow:
                        time.sleep(0.01)
            except (BrokenPipeError, ConnectionResetError):
                pass


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True


srv = Server(("127.0.0.1", 0), Handler)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_address[1]}"

lib = ctypes.CDLL(str(LIB))
for fn in ("vtc_start", "vtc_probe", "vtc_open", "vtc_status", "vtc_subtitles", "vtc_log"):
    getattr(lib, fn).restype = ctypes.c_void_p
lib.vtc_start.argtypes = [ctypes.c_char_p]
lib.vtc_probe.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
lib.vtc_open.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
lib.vtc_close.argtypes = [ctypes.c_char_p]
lib.vtc_status.argtypes = [ctypes.c_char_p]
lib.vtc_subtitles.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.c_int64, ctypes.c_int]
lib.vtc_free.argtypes = [ctypes.c_void_p]


def call(fn, *args):
    p = getattr(lib, fn)(*[a.encode() if isinstance(a, str) else a for a in args])
    s = ctypes.string_at(p).decode()
    lib.vtc_free(p)
    return json.loads(s)


def get(url, headers=None, timeout=120):
    req = urllib.request.Request(url, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, dict(r.headers), r.read()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read()


def ffprobe_json(path, *extra):
    return json.loads(sh("ffprobe", "-v", "error", "-of", "json", *extra, path))


def first_video_frame_is_key(path) -> bool:
    j = ffprobe_json(path, "-select_streams", "v", "-show_frames", "-read_intervals", "%+#1", "-show_entries", "frame=key_frame,pict_type")
    frames = j.get("frames", [])
    return bool(frames) and frames[0].get("key_frame") == 1


def video_hashes(path):
    out = sh("ffmpeg", "-v", "error", "-i", path, "-map", "0:v", "-f", "framemd5", "-")
    return [l.split(",")[-1].strip() for l in out.splitlines() if l and not l.startswith("#")]


def playlist(url):
    st, _, body = get(url)
    check(st == 200, f"playlist {url.rsplit('/', 1)[-1]} answers 200")
    text = body.decode()
    durs = [float(x) for x in re.findall(r"#EXTINF:([\d.]+),", text)]
    names = re.findall(r"^(\d+)\.ts$", text, re.M)
    td = int(re.search(r"#EXT-X-TARGETDURATION:(\d+)", text).group(1))
    return text, durs, names, td


def open_film(name, plan):
    p = dict(plan)
    p.setdefault("name", name)
    j = call("vtc_open", f"{BASE}/{name}", json.dumps(p))
    check(j.get("ok"), f"{name}: opens ({j.get('error')})")
    return j


def fetch_all(media_url, n, into: Path):
    base = media_url.rsplit("/", 1)[0]
    into.mkdir(parents=True, exist_ok=True)
    paths = []
    for i in range(n):
        st, h, body = get(f"{base}/{i}.ts")
        check(st == 200 and h.get("Content-Type") == "video/mp2t" and len(body) > 188, f"segment {i}: 200, MPEG-TS, {len(body)} bytes")
        check(body[0] == 0x47 and body[188] == 0x47, f"segment {i}: starts on TS packets")
        p = into / f"{i}.ts"
        p.write_bytes(body)
        paths.append(p)
        print(f"      {i}: {segment_summary(p)}", flush=True)
    return paths


def segment_summary(path):
    """What a segment holds, in one line: per stream, its packets, their times (first, last), the
    first picture packet's flags, and bytes."""
    out = sh("ffprobe", "-v", "error", "-show_entries", "packet=stream_index,pts_time,dts_time,flags,size", "-of", "csv=p=0", path)
    streams = {}
    for line in out.splitlines():
        parts = line.split(",")
        if len(parts) < 5:
            continue
        si, pts, dts, size, flags = parts[0], parts[1], parts[2], parts[3], parts[4]
        d = streams.setdefault(si, {"n": 0, "first": pts, "last": pts, "bytes": 0, "flags": flags, "firstdts": dts})
        d["n"] += 1
        d["last"] = pts
        d["bytes"] += int(size or 0)
    return " | ".join(f"s{k}: {v['n']} pkts {v['first']}..{v['last']} (dts {v['firstdts']}) first {v['flags']} {v['bytes']} B" for k, v in sorted(streams.items()))


def joined(paths, into: Path):
    out = into / "all.ts"
    with open(out, "wb") as f:
        for p in paths:
            f.write(p.read_bytes())
    return out


def decodes_clean(path):
    r = subprocess.run(["ffmpeg", "-v", "error", "-i", str(path), "-fps_mode", "passthrough", "-enc_time_base", "-1", "-f", "null", "-"], capture_output=True, text=True)
    return r.returncode == 0 and not r.stderr.strip(), r.stderr.strip()[:500]


def duration_of(path):
    j = ffprobe_json(path, "-show_entries", "format=duration")
    return float(j["format"]["duration"])


def stream_info(path):
    return ffprobe_json(path, "-show_streams")["streams"]


def monotonic_dts(path):
    j = ffprobe_json(path, "-show_packets", "-show_entries", "packet=stream_index,dts_time")
    last = {}
    for p in j["packets"]:
        s, d = p["stream_index"], p.get("dts_time")
        if d is None:
            continue
        d = float(d)
        if s in last and d <= last[s] - 1e-6:
            return False, f"stream {s}: dts {d} after {last[s]}"
        last[s] = d
    return True, ""


def test_start():
    print("start", flush=True)
    j = call("vtc_start", None)
    check(j.get("ok") and j.get("port", 0) > 0 and len(j.get("key", "")) == 24, f"the server starts ({j})")
    again = call("vtc_start", None)
    check(again.get("port") == j.get("port"), "starting again gives the same server")
    return j


def test_probe():
    print("probe", flush=True)
    j = call("vtc_probe", f"{BASE}/h264_dts.mkv", json.dumps({"name": "h264_dts.mkv"}))
    check(j.get("ok"), f"probes the DTS film ({j.get('error')})")
    check(abs(j["duration"] - 40) < 0.5, f"its duration ({j['duration']})")
    st = j["streams"]
    check(st[0]["type"] == "video" and st[0]["codec"] == "h264" and st[0]["width"] == 1280, "its picture: H.264 1280x720")
    check(st[1]["type"] == "audio" and st[1]["codec"] == "dts" and st[1]["channels"] == 6, f"its sound: DTS 6 channels ({st[1]})")
    subs = [s for s in st if s["type"] == "subtitle"]
    check(len(subs) == 36 and all(s["text"] for s in subs), f"36 text subtitle tracks ({len(subs)})")
    check(subs[0].get("lang") == "l00", f"languages read ({subs[0].get('lang')})")
    h = call("vtc_probe", f"{BASE}/hevc10_truehd.mkv", "{}")
    v = h["streams"][0]
    check(v["codec"] == "hevc" and v["bit_depth"] == 10 and v["profile_id"] == 2, f"HEVC Main 10 read from its header ({v})")
    check(h["streams"][1]["codec"] == "truehd", "TrueHD")
    m = call("vtc_probe", f"{BASE}/h264_aac_moovend.mp4", "{}")
    check(m.get("ok") and m["format"].startswith("mov"), "an MP4 with its index at the end")
    bad = call("vtc_probe", f"{BASE}/missing.mkv", "{}")
    check(not bad.get("ok") and "404" in bad.get("error", ""), f"a missing film fails with its reason ({bad.get('error')})")
    junk = call("vtc_probe", "https://example.com/x.mkv", "{}")
    check(not junk.get("ok"), "https is refused (the app's relay fetches it)")


def full_check(name, plan, want_audio, expect_dur, work, v_codec="h264", pix=None, channels=None):
    print(f"{name}: {plan.get('audio_mode', 'copy')}", flush=True)
    j = open_film(name, plan)
    text, durs, names, td = playlist(j["media"])
    check(len(durs) == j["segments"] == len(names), f"{len(durs)} segments in the playlist")
    check(abs(sum(durs) - expect_dur) < 0.6, f"their lengths add up to the film ({sum(durs):.2f} s)")
    check(td >= max(durs) - 0.001, f"TARGETDURATION {td} covers the longest ({max(durs):.2f})")
    check("#EXT-X-ENDLIST" in text and "#EXT-X-PLAYLIST-TYPE:VOD" in text, "a VOD playlist")
    d = work / name
    paths = fetch_all(j["media"], j["segments"], d)
    for i, p in enumerate(paths):
        check(first_video_frame_is_key(p), f"segment {i} starts on a keyframe")
    all_ts = joined(paths, d)
    ok, err = decodes_clean(all_ts)
    check(ok, f"the whole film decodes with no errors {err}")
    dur = duration_of(all_ts)
    check(abs(dur - expect_dur) < 0.6, f"the whole film lasts {dur:.2f} s")
    mono, why = monotonic_dts(all_ts)
    check(mono, f"decode times only go forward {why}")
    st = stream_info(all_ts)
    vs = [s for s in st if s["codec_type"] == "video"]
    aus = [s for s in st if s["codec_type"] == "audio"]
    check(len(vs) == 1 and vs[0]["codec_name"] == v_codec, f"one picture, {v_codec}")
    if pix:
        check(vs[0].get("pix_fmt") == pix, f"still {pix} ({vs[0].get('pix_fmt')})")
    check(len(aus) == 1 and aus[0]["codec_name"] == want_audio, f"one sound, {want_audio} ({aus[0]['codec_name'] if aus else None})")
    if channels:
        check(aus[0]["channels"] == channels, f"{channels} channels")
    src_hashes = video_hashes(FIX / name)
    out_hashes = video_hashes(all_ts)
    check(len(out_hashes) == len(src_hashes), f"every frame there ({len(out_hashes)} of {len(src_hashes)})")
    check(out_hashes == src_hashes, "every frame exactly the source's")
    s = call("vtc_status", j["id"])
    check(s.get("ok") and s["produced"] >= j["segments"] and s["error"] is None, f"status: {s.get('produced')} made, no error ({s.get('error')})")
    return j, paths


def test_jumps(j, seq_paths, work):
    print("jumps", flush=True)
    base = j["media"].rsplit("/", 1)[0]
    n = j["segments"]
    order = [min(10, n - 1), 3, min(15, n - 1), min(16, n - 1), 0, n - 1]
    d = work / "jumps"
    d.mkdir(parents=True, exist_ok=True)
    for k in order:
        st, _, body = get(f"{base}/{k}.ts")
        check(st == 200, f"jump to segment {k}")
        p = d / f"{k}.ts"
        p.write_bytes(body)
        check(first_video_frame_is_key(p), f"segment {k} (jumped to) starts on a keyframe")
        check(video_hashes(p) == video_hashes(seq_paths[k]), f"segment {k} has the same pictures as when played through")


def test_hls_read(j):
    print("read as HLS by FFmpeg", flush=True)
    r = subprocess.run(["ffmpeg", "-v", "error", "-i", j["media"], "-f", "null", "-"], capture_output=True, text=True)
    check(r.returncode == 0, f"FFmpeg plays the playlist through {r.stderr[-300:]}")
    r = subprocess.run(["ffmpeg", "-v", "error", "-ss", "21", "-i", j["media"], "-t", "4", "-f", "null", "-"], capture_output=True, text=True)
    check(r.returncode == 0, f"FFmpeg seeks to 21 s in it {r.stderr[-300:]}")
    r = subprocess.run(["ffmpeg", "-v", "error", "-i", j["url"], "-t", "4", "-f", "null", "-"], capture_output=True, text=True)
    check(r.returncode == 0, f"the master playlist plays too {r.stderr[-300:]}")


def test_subtitles(j):
    print("subtitle lines", flush=True)
    s = call("vtc_subtitles", j["id"], 2, 0, 100)
    check(s.get("ok") and not s["bitmap"] and s.get("codec") == "subrip", f"track 2 is read, as SubRip ({s.get('error') or s.get('codec')})")
    texts = [l["text"] for l in s["lines"]]
    check(len(texts) == SUB_LINES and texts[0] == "l00 line 1", f"all {SUB_LINES} lines, in order ({texts[:2]})")
    first = s["lines"][0]
    check(abs(first["start"] - 1) < 0.05 and abs(first["end"] - 2.5) < 0.05, f"with their times ({first})")
    later = call("vtc_subtitles", j["id"], 2, 20000, 100)
    check(all(l["end"] >= 20 for l in later["lines"]) and len(later["lines"]) < SUB_LINES, "asked from 20 s: only lines from there")
    a = call("vtc_subtitles", j["id"], 37, 0, 5)
    check(a.get("ok") and "[Script Info]" in a.get("header", "") and a["lines"], "the ASS track: its header and lines")
    no = call("vtc_subtitles", j["id"], 30, 0, 5)
    check(not no.get("ok"), "a track not in the plan isn't read")


def test_pictures(work):
    print("subtitle pictures (PGS)", flush=True)
    j, _ = full_check("h264_pgs.mkv", {"video": 0, "audio": 1, "audio_mode": "copy", "subtitles": [2, 3]}, "aac", 20, work)
    s = call("vtc_subtitles", j["id"], 2, 0, 100)
    check(s.get("ok") and s["bitmap"] and s["codec"] == "hdmv_pgs_subtitle", f"the PGS track is read as pictures ({s.get('error')})")
    lines = s["lines"]
    check(len(lines) == PGS_LINES, f"all {PGS_LINES} pictures ({len(lines)})")
    import base64

    for i, l in enumerate(lines):
        on = 3 * i + 1
        check(abs(l["start"] - on) < 0.05 and abs(l["end"] - (on + 1.5)) < 0.05, f"picture {i + 1}: {l['start']:.2f} to {l['end']:.2f} s")
        check((l["x"], l["y"], l["w"], l["h"], l["frame_w"], l["frame_h"]) == (860, 980, PGS_W, PGS_H, 1920, 1080), f"picture {i + 1}: placed on its frame")
        png = base64.b64decode(l["png"])
        w, h, rows = png_pixels(png)
        check((w, h) == (PGS_W, PGS_H), f"picture {i + 1}: a {w}x{h} PNG")
        px = {bytes(r[x * 4:x * 4 + 4]) for r in rows for x in range(w)}
        check(all(p[3] == 255 and min(p[:3]) >= 235 for p in px), f"picture {i + 1}: every pixel opaque white ({sorted(px)[:2]})")
        if i == 0:
            check(len(png) < PGS_W * PGS_H * 4 // 10, f"compressed: {len(png)} bytes for {PGS_W * PGS_H * 4} of pixels")
    t = call("vtc_subtitles", j["id"], 3, 0, 100)
    check(t.get("ok") and not t["bitmap"] and [l["text"] for l in t["lines"]][:1] == ["l01 line 1"], "the SRT track beside it")
    since = call("vtc_subtitles", j["id"], 2, 9000, 100)
    check([round(l["start"]) for l in since["lines"]] == [10, 13, 16], f"asked from 9 s: the pictures from there ({[l['start'] for l in since['lines']]})")
    lib.vtc_close(j["id"].encode())


def test_errors(j):
    print("errors", flush=True)
    base = j["media"].rsplit("/", 1)[0]
    root = base.rsplit("/", 1)[0]
    st, _, _ = get(f"{base}/{j['segments'] + 5}.ts")
    check(st == 503 or st == 404, f"a segment past the end: {st}")
    st, _, _ = get(f"{root}/nosuchfilm/0.ts")
    check(st == 404, "an unknown film: 404")
    port = root.split("/")[2]
    st, _, _ = get(f"http://{port}/wrongkey/{j['id']}/0.ts")
    check(st == 404, "without the key: 404")
    st, _, _ = get(f"{base}/abc.ts")
    check(st == 404, "a name that isn't a segment: 404")
    bad = call("vtc_open", f"{BASE}/h264_flac.mkv", json.dumps({"video": 5, "audio": 1}))
    check(not bad.get("ok"), f"a plan naming a stream that isn't there fails ({bad.get('error')})")
    bad = call("vtc_open", f"{BASE}/h264_flac.mkv", "not json")
    check(not bad.get("ok"), "a plan that isn't JSON fails")


def test_range(j):
    print("Range", flush=True)
    base = j["media"].rsplit("/", 1)[0]
    _, _, whole = get(f"{base}/2.ts")
    st, h, part = get(f"{base}/2.ts", {"Range": "bytes=1000-1999"})
    check(st == 206 and part == whole[1000:2000] and h.get("Content-Range") == f"bytes 1000-1999/{len(whole)}", "a part of a segment")


def test_parallel(j):
    print("two asking at once", flush=True)
    base = j["media"].rsplit("/", 1)[0]
    res = [None, None]

    def ask(i):
        res[i] = get(f"{base}/7.ts")[2]

    ts = [threading.Thread(target=ask, args=(i,)) for i in range(2)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    check(res[0] and res[0] == res[1], "both get the same segment")


def test_close_while_waiting():
    print("closed while a segment is wanted", flush=True)
    j = open_film("hevc10_truehd.mkv", {"video": 0, "audio": 1, "audio_mode": "ac3", "timeout_ms": 20000})
    base = j["media"].rsplit("/", 1)[0]
    slow = call("vtc_open", f"{BASE}/slow/hevc10_truehd.mkv", json.dumps({"video": 0, "audio": 1, "audio_mode": "ac3", "name": "x.mkv"}))
    check(slow.get("ok"), "opens through the slow server")
    sbase = slow["media"].rsplit("/", 1)[0]
    out = {}

    def ask():
        t0 = time.time()
        out["r"] = get(f"{sbase}/9.ts", timeout=60)[0]
        out["t"] = time.time() - t0

    t = threading.Thread(target=ask)
    t.start()
    time.sleep(0.5)
    call_close = lib.vtc_close
    call_close(slow["id"].encode())
    t.join(30)
    check(not t.is_alive() and out.get("t", 99) < 15, f"the request ends soon after ({out})")
    lib.vtc_close(j["id"].encode())
    st, _, _ = get(f"{base}/0.ts")
    check(st == 404, "a closed film: 404")


def test_slow_source(work):
    print("a source that drips (a torrent)", flush=True)
    j = call("vtc_open", f"{BASE}/slow/h264_flac.mkv", json.dumps({"video": 0, "audio": 1, "audio_mode": "ac3", "name": "h264_flac.mkv"}))
    check(j.get("ok"), f"opens ({j.get('error')})")
    paths = fetch_all(j["media"], min(4, j["segments"]), work / "slow")
    ok, err = decodes_clean(joined(paths, work / "slow"))
    check(ok, f"its first segments decode {err}")
    lib.vtc_close(j["id"].encode())


def main():
    make_fixtures()
    work = WORK / "out"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    test_start()
    test_probe()
    subs = [2, 3, 4, 37]
    j, seq = full_check("h264_dts.mkv", {"video": 0, "audio": 1, "audio_mode": "ac3", "subtitles": subs}, "ac3", 40, work, channels=6)
    test_jumps(j, seq, work)
    test_hls_read(j)
    test_subtitles(j)
    test_errors(j)
    test_range(j)
    test_parallel(j)
    lib.vtc_close(j["id"].encode())
    j, _ = full_check("hevc10_truehd.mkv", {"video": 0, "audio": 1, "audio_mode": "ac3"}, "ac3", 30, work, v_codec="hevc", pix="yuv420p10le", channels=6)
    lib.vtc_close(j["id"].encode())
    j, _ = full_check("h264_aac_moovend.mp4", {"video": 0, "audio": 1, "audio_mode": "copy"}, "aac", 30, work)
    lib.vtc_close(j["id"].encode())
    j, _ = full_check("h264_flac.mkv", {"video": 0, "audio": 1, "audio_mode": "ac3"}, "ac3", 20, work, channels=2)
    lib.vtc_close(j["id"].encode())
    j, _ = full_check("h264_eac3.mkv", {"video": 0, "audio": 1, "audio_mode": "copy"}, "eac3", 20, work)
    lib.vtc_close(j["id"].encode())
    j, seq = full_check("nocues.mkv", {"video": 0, "audio": 1, "audio_mode": "copy", "index_budget": 65536}, "aac", 30, work)
    check(not j["indexed"], "a film with no index is cut by time")
    test_jumps(j, seq, work)
    lib.vtc_close(j["id"].encode())
    test_pictures(work)
    test_close_while_waiting()
    test_slow_source(work)
    log = call("vtc_log")
    print("\nthe converter's log (last lines):")
    for line in log["lines"][-15:]:
        print("   ", line)
    print("\nall passed" if not failures else f"\n{failures} failed")


if __name__ == "__main__":
    main()

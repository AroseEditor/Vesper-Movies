#!/usr/bin/env python3
"""Builds VyseTV's TV converter (src/, vtc.h): one shared library with FFmpeg inside it.

    python3 native/tvconv/build.py linux-x64 <out>        for the tests (test/run_tests.py)
    python3 native/tvconv/build.py linux-x64-asan <out>   the same, with AddressSanitizer
    python3 native/tvconv/build.py tizen-arm <out>        for Samsung TVs (Tizen's own compiler,
                                                          after tool/tizen/setup.sh)

FFmpeg 7.1.1 and zlib 1.3.1 are fetched (checked against their SHA-256), built static with only
what the converter uses, and linked into libvyse_tvconv.so, which exports the vtc_* functions
and nothing else. FFmpeg is built without its GPL parts (LGPL 2.1 or later); VyseTV itself is
GPL 3, which takes it either way.
"""

import hashlib
import os
import shutil
import subprocess
import sys
import tarfile
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = HERE / "src"
SOURCES = ["util.c", "http_src.c", "media.c", "conv.c", "vtc.c"]

FFMPEG = ("ffmpeg-7.1.1", "https://ffmpeg.org/releases/ffmpeg-7.1.1.tar.xz",
          "733984395e0dbbe5c046abda2dc49a5544e7e0e1e2366bba849222ae9e3a03b1")
ZLIB = ("zlib-1.3.1", "https://zlib.net/fossils/zlib-1.3.1.tar.gz",
        "9a93b2b7dfdac77ceba5a558a580e74667dd6fede4585b91eefb60f03b72df23")

FFMPEG_FLAGS = [
    "--disable-autodetect", "--enable-zlib", "--disable-shared", "--enable-static", "--enable-pic",
    "--disable-programs", "--disable-doc", "--disable-debug", "--disable-network",
    "--disable-avdevice", "--disable-avfilter", "--disable-swscale", "--disable-postproc",
    "--enable-avcodec", "--enable-avformat", "--enable-avutil", "--enable-swresample",
    "--disable-iconv", "--disable-everything",
    "--enable-demuxer=matroska,mov,avi,mpegts",
    "--enable-muxer=mpegts,adts",
    "--enable-decoder=dca,truehd,mlp,flac,alac,opus,vorbis,wmav2,"
    "pcm_s16le,pcm_s16be,pcm_s24le,pcm_s24be,pcm_s32le,pcm_f32le,pcm_bluray,pcm_dvd,"
    "pgssub,dvdsub,dvbsub",
    "--enable-encoder=ac3",
    "--enable-parser=h264,hevc,aac,ac3,dca,mlp,flac,opus,vorbis,mpegaudio,mpegvideo,vc1,dvdsub,dvbsub,av1,vp9",
    "--enable-bsf=h264_mp4toannexb,hevc_mp4toannexb",
]


def run(cmd, cwd=None, env=None):
    print("$", " ".join(str(c) for c in cmd), flush=True)
    subprocess.run([str(c) for c in cmd], cwd=cwd, env=env, check=True)


def fetch(spec, into: Path) -> Path:
    name, url, sha = spec
    into.mkdir(parents=True, exist_ok=True)
    archive = into / url.rsplit("/", 1)[1]
    if not archive.exists() or hashlib.sha256(archive.read_bytes()).hexdigest() != sha:
        print(f"fetching {url}", flush=True)
        with urllib.request.urlopen(url, timeout=300) as r:
            archive.write_bytes(r.read())
    got = hashlib.sha256(archive.read_bytes()).hexdigest()
    if got != sha:
        raise SystemExit(f"{archive.name}: SHA-256 {got}, expected {sha}")
    src = into / name
    if not src.exists():
        with tarfile.open(archive) as t:
            t.extractall(into, filter="data")
    return src


def target_env(target: str):
    """(cc, ar, ranlib, cflags, ldflags, ffmpeg cross flags) for [target]."""
    if target.startswith("linux-x64"):
        return "gcc", "ar", "ranlib", ["-O2", "-fPIC"], [], ["--disable-x86asm"]
    if target == "tizen-arm":
        studio = Path(os.environ.get("TIZEN_STUDIO", Path.home() / "tizen-studio"))
        tc = studio / "tools" / "arm-linux-gnueabi-gcc-9.2" / "bin"
        sysroot = studio / "platforms" / "tizen-6.0" / "iot-headed" / "rootstraps" / "iot-headed-6.0-device.core"
        for need in (tc / "arm-linux-gnueabi-gcc", sysroot):
            if not need.exists():
                raise SystemExit(f"missing: {need} (tool/tizen/setup.sh installs it)")
        cc = f"{tc}/arm-linux-gnueabi-gcc --sysroot={sysroot}"
        arch = ["-march=armv7-a", "-mfpu=neon", "-mfloat-abi=softfp", "-O2", "-fPIC"]
        cross = ["--enable-cross-compile", "--arch=arm", "--cpu=armv7-a", "--target-os=linux",
                 f"--cross-prefix={tc}/arm-linux-gnueabi-", f"--sysroot={sysroot}", "--enable-neon",
                 "--enable-vfp"]
        return cc, f"{tc}/arm-linux-gnueabi-ar", f"{tc}/arm-linux-gnueabi-ranlib", arch, [], cross
    raise SystemExit(f"unknown target {target}")


def build_zlib(src: Path, prefix: Path, cc: str, ar: str, ranlib: str, cflags):
    if (prefix / "lib" / "libz.a").exists():
        return
    work = prefix.parent / "zlib-build"
    shutil.rmtree(work, ignore_errors=True)
    shutil.copytree(src, work)
    env = dict(os.environ, CC=cc, AR=ar, RANLIB=ranlib, CFLAGS=" ".join(cflags))
    run(["sh", "./configure", "--static", f"--prefix={prefix}"], cwd=work, env=env)
    run(["make", f"-j{os.cpu_count() or 2}", "libz.a"], cwd=work, env=env)
    run(["make", "install"], cwd=work, env=env)


def build_ffmpeg(src: Path, prefix: Path, zlib: Path, cc: str, cflags, cross):
    if (prefix / "lib" / "libavformat.a").exists():
        return
    work = prefix.parent / "ffmpeg-build"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    flags = list(FFMPEG_FLAGS) + list(cross) + [
        f"--prefix={prefix}", f"--cc={cc}",
        "--extra-cflags=" + " ".join(cflags + ["-ffunction-sections", "-fdata-sections", f"-I{zlib}/include"]),
        f"--extra-ldflags=-L{zlib}/lib",
        "--pkg-config=false",
    ]
    run([src / "configure"] + flags, cwd=work)
    run(["make", f"-j{os.cpu_count() or 2}"], cwd=work)
    run(["make", "install"], cwd=work)


def build_library(target: str, out: Path, ffmpeg: Path, zlib: Path, cc: str, cflags):
    out.mkdir(parents=True, exist_ok=True)
    exports = out / "exports.map"
    exports.write_text("{ global: vtc_*; local: *; };\n")
    asan = target.endswith("-asan")
    flags = list(cflags) + ["-std=gnu11", "-Wall", "-Wextra", "-Wno-unused-parameter", "-Wno-missing-field-initializers",
                            "-fvisibility=hidden", "-ffunction-sections", "-fdata-sections", f"-I{ffmpeg}/include", f"-I{zlib}/include"]
    if asan:
        flags += ["-fsanitize=address,undefined", "-fno-omit-frame-pointer", "-g", "-O1", "-DVTC_LOG_STDERR"]
    libs = [ffmpeg / "lib" / n for n in ("libavformat.a", "libavcodec.a", "libswresample.a", "libavutil.a")]
    link = ["-shared", "-o", out / "libvyse_tvconv.so", "-Wl,-soname,libvyse_tvconv.so",
            f"-Wl,--version-script={exports}", "-Wl,--gc-sections", "-Wl,-z,noexecstack",
            "-Wl,--exclude-libs,ALL"] + libs + [zlib / "lib" / "libz.a", "-lpthread", "-lm"]
    if not asan:
        link.append("-s")
    run(cc.split() + flags + [SRC / s for s in SOURCES] + link)


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    target, out = sys.argv[1], Path(sys.argv[2]).resolve()
    cache = Path(os.environ.get("VYSE_TVCONV_CACHE", HERE / "build" / "cache"))
    deps = cache / f"deps-{target.replace('-asan', '')}"
    cc, ar, ranlib, cflags, _, cross = target_env(target)
    ffsrc = fetch(FFMPEG, cache / "src")
    zsrc = fetch(ZLIB, cache / "src")
    zlib = deps / "zlib"
    ffmpeg = deps / "ffmpeg"
    build_zlib(zsrc, zlib, cc, ar, ranlib, cflags)
    build_ffmpeg(ffsrc, ffmpeg, zlib, cc, cflags, cross)
    build_library(target, out, ffmpeg, zlib, cc, cflags)
    print(f"built {out / 'libvyse_tvconv.so'}")


if __name__ == "__main__":
    main()

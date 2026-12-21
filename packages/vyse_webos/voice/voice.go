package main

import (
	"encoding/binary"
	"encoding/json"
	"errors"
	"os"
	"sort"
	"strings"
	"sync"
	"time"

	lksdk "github.com/livekit/server-sdk-go/v2"
	"github.com/pion/rtp"
	"github.com/pion/webrtc/v4"
)

func main() {}

const (
	sampleRate = 48000
	channels   = 2
	frame      = sampleRate / 50
	frameLen   = frame * channels
	maxQueue   = 10
	prebuffer  = 3
)

type snapshot struct {
	State    string          `json:"state"`
	Error    string          `json:"error,omitempty"`
	Me       string          `json:"me,omitempty"`
	People   map[string]bool `json:"people"`
	Speaking []string        `json:"speaking"`
	Output   string          `json:"output,omitempty"`
}

var (
	mu       sync.Mutex
	state    = "off"
	failure  string
	room     *lksdk.Room
	speaking []string
	deafened bool
	volumes  = map[string]float64{}
	voices   = map[string]*voice{}
	tones    []*tone
)

func snapshotJSON() string {
	mu.Lock()
	defer mu.Unlock()
	s := snapshot{State: state, Error: failure, People: map[string]bool{}, Speaking: speaking, Output: outputName()}
	if s.Speaking == nil {
		s.Speaking = []string{}
	}
	if room != nil {
		if lp := room.LocalParticipant; lp != nil {
			s.Me = lp.Identity()
			s.People[s.Me] = false
		}
		for _, p := range room.GetRemoteParticipants() {
			on := false
			for _, pub := range p.TrackPublications() {
				if pub.Kind() == lksdk.TrackKindAudio && !pub.IsMuted() {
					on = true
				}
			}
			s.People[p.Identity()] = on
		}
	}
	b, _ := json.Marshal(s)
	return string(b)
}

func join(url, token string) {
	mu.Lock()
	if state == "connecting" || state == "on" {
		mu.Unlock()
		return
	}
	state, failure, speaking = "connecting", "", nil
	mu.Unlock()
	go func() {
		cb := lksdk.NewRoomCallback()
		cb.OnTrackSubscribed = onTrack
		cb.OnTrackUnsubscribed = func(track *webrtc.TrackRemote, pub *lksdk.RemoteTrackPublication, rp *lksdk.RemoteParticipant) {
			mu.Lock()
			delete(voices, pub.SID())
			mu.Unlock()
		}
		cb.OnActiveSpeakersChanged = func(ps []lksdk.Participant) {
			ids := make([]string, 0, len(ps))
			for _, p := range ps {
				ids = append(ids, p.Identity())
			}
			sort.Strings(ids)
			mu.Lock()
			speaking = ids
			mu.Unlock()
		}
		cb.OnDisconnected = func() { ended("") }
		r, err := lksdk.ConnectToRoomWithToken(url, token, cb, lksdk.WithAutoSubscribe(true))
		mu.Lock()
		defer mu.Unlock()
		if err != nil {
			state, failure = "failed", err.Error()
			return
		}
		if state != "connecting" {
			go r.Disconnect()
			return
		}
		room, state = r, "on"
		startOutput()
	}()
}

func leave() {
	mu.Lock()
	r := room
	room = nil
	state, failure, speaking = "off", "", nil
	voices = map[string]*voice{}
	mu.Unlock()
	if r != nil {
		r.Disconnect()
	}
}

func ended(reason string) {
	mu.Lock()
	defer mu.Unlock()
	if state == "off" {
		return
	}
	room = nil
	voices = map[string]*voice{}
	speaking = nil
	if reason != "" {
		state, failure = "failed", reason
	} else {
		state = "off"
	}
}

type voice struct {
	who     string
	dec     decoder
	queue   [][]int16
	started bool
	lastSeq uint16
	haveSeq bool
}

func onTrack(track *webrtc.TrackRemote, pub *lksdk.RemoteTrackPublication, rp *lksdk.RemoteParticipant) {
	if track.Kind() != webrtc.RTPCodecTypeAudio {
		return
	}
	dec, err := newDecoder()
	if err != nil {
		return
	}
	v := &voice{who: rp.Identity(), dec: dec}
	red := strings.EqualFold(track.Codec().MimeType, "audio/red")
	mu.Lock()
	voices[pub.SID()] = v
	mu.Unlock()
	go func() {
		defer dec.Close()
		pcm := make([]int16, 5760*channels)
		for {
			pkt, _, err := track.ReadRTP()
			if err != nil {
				return
			}
			mu.Lock()
			alive := voices[pub.SID()] == v
			mu.Unlock()
			if !alive {
				return
			}
			payload := pkt.Payload
			if red {
				payload = redPrimary(payload)
			}
			if len(payload) == 0 {
				continue
			}
			v.receive(pkt, payload, pcm)
		}
	}()
}

func (v *voice) receive(pkt *rtp.Packet, payload []byte, pcm []int16) {
	if v.haveSeq {
		gap := int(pkt.SequenceNumber - v.lastSeq - 1)
		if gap < 0 || gap > 1000 {
			return
		}
		for i := 0; i < gap && i < 3; i++ {
			if n, err := v.dec.Decode(nil, pcm[:frameLen]); err == nil && n > 0 {
				v.push(pcm[:n*channels])
			}
		}
	}
	v.lastSeq, v.haveSeq = pkt.SequenceNumber, true
	n, err := v.dec.Decode(payload, pcm)
	if err != nil || n <= 0 {
		return
	}
	v.push(pcm[:n*channels])
}

func (v *voice) push(samples []int16) {
	mu.Lock()
	defer mu.Unlock()
	for len(samples) >= frameLen {
		f := make([]int16, frameLen)
		copy(f, samples[:frameLen])
		v.queue = append(v.queue, f)
		samples = samples[frameLen:]
	}
	if len(v.queue) > maxQueue {
		v.queue = v.queue[len(v.queue)-maxQueue:]
	}
}

func redPrimary(p []byte) []byte {
	i, skip := 0, 0
	for i < len(p) {
		if p[i]&0x80 == 0 {
			i++
			if i+skip > len(p) {
				return nil
			}
			return p[i+skip:]
		}
		if i+4 > len(p) {
			return nil
		}
		skip += int(binary.BigEndian.Uint16(p[i+2:i+4]) & 0x3ff)
		i += 4
	}
	return nil
}

type tone struct {
	pcm []int16
	at  int
	vol float64
}

func playWav(path string, vol float64) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	pcm, err := wavTo48kStereo(data)
	if err != nil {
		return err
	}
	mu.Lock()
	tones = append(tones, &tone{pcm: pcm, vol: vol})
	mu.Unlock()
	startOutput()
	return nil
}

func wavTo48kStereo(b []byte) ([]int16, error) {
	if len(b) < 12 || string(b[0:4]) != "RIFF" || string(b[8:12]) != "WAVE" {
		return nil, errors.New("not a WAV file")
	}
	var rate, chans, bits int
	var data []byte
	for i := 12; i+8 <= len(b); {
		id, size := string(b[i:i+4]), int(binary.LittleEndian.Uint32(b[i+4:i+8]))
		body := i + 8
		if body+size > len(b) {
			size = len(b) - body
		}
		switch id {
		case "fmt ":
			if size >= 16 {
				chans = int(binary.LittleEndian.Uint16(b[body+2:]))
				rate = int(binary.LittleEndian.Uint32(b[body+4:]))
				bits = int(binary.LittleEndian.Uint16(b[body+14:]))
			}
		case "data":
			data = b[body : body+size]
		}
		i = body + size + size%2
	}
	if bits != 16 || chans < 1 || rate <= 0 || data == nil {
		return nil, errors.New("only 16-bit PCM WAV")
	}
	in := len(data) / 2 / chans
	out := int(int64(in) * sampleRate / int64(rate))
	pcm := make([]int16, out*channels)
	for i := 0; i < out; i++ {
		src := int(int64(i) * int64(rate) / sampleRate)
		if src >= in {
			src = in - 1
		}
		l := int16(binary.LittleEndian.Uint16(data[(src*chans)*2:]))
		r := l
		if chans > 1 {
			r = int16(binary.LittleEndian.Uint16(data[(src*chans+1)*2:]))
		}
		pcm[i*2], pcm[i*2+1] = l, r
	}
	return pcm, nil
}

var (
	outMu     sync.Mutex
	outActive bool
	outKind   string
)

func outputName() string {
	outMu.Lock()
	defer outMu.Unlock()
	return outKind
}

func startOutput() {
	outMu.Lock()
	if outActive {
		outMu.Unlock()
		return
	}
	outActive = true
	outMu.Unlock()
	go func() {
		defer func() {
			outMu.Lock()
			outActive, outKind = false, ""
			outMu.Unlock()
		}()
		out, kind, err := openOutput(sampleRate, channels)
		if err != nil {
			mu.Lock()
			if state == "on" {
				failure = "no sound output: " + err.Error()
			}
			mu.Unlock()
			return
		}
		defer out.Close()
		outMu.Lock()
		outKind = kind
		outMu.Unlock()
		mix := make([]int16, frameLen)
		acc := make([]int32, frameLen)
		idle := time.Time{}
		for {
			busy := mixFrame(acc, mix)
			if busy {
				idle = time.Time{}
			} else if idle.IsZero() {
				idle = time.Now()
			} else if time.Since(idle) > 2*time.Second {
				return
			}
			if err := out.Write(mix); err != nil {
				return
			}
		}
	}()
}

func mixFrame(acc []int32, mix []int16) bool {
	for i := range acc {
		acc[i] = 0
	}
	mu.Lock()
	busy := state == "on" || len(tones) > 0
	if !deafened {
		for _, v := range voices {
			if !v.started {
				if len(v.queue) < prebuffer {
					continue
				}
				v.started = true
			}
			if len(v.queue) == 0 {
				v.started = false
				continue
			}
			f := v.queue[0]
			v.queue = v.queue[1:]
			g, ok := volumes[v.who]
			if !ok {
				g = 1
			}
			for i, s := range f {
				acc[i] += int32(float64(s) * g)
			}
		}
	}
	kept := tones[:0]
	for _, t := range tones {
		for i := 0; i < frameLen && t.at < len(t.pcm); i++ {
			acc[i] += int32(float64(t.pcm[t.at]) * t.vol)
			t.at++
		}
		if t.at < len(t.pcm) {
			kept = append(kept, t)
		}
	}
	tones = kept
	mu.Unlock()
	for i, s := range acc {
		if s > 32767 {
			s = 32767
		} else if s < -32768 {
			s = -32768
		}
		mix[i] = int16(s)
	}
	return busy
}

type decoder interface {
	Decode(packet []byte, pcm []int16) (int, error)
	Close()
}

type output interface {
	Write(interleaved []int16) error
	Close()
}

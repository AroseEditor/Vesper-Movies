package nntpserver

import (
	"bufio"
	"bytes"
	"context"
	"fmt"
	"math/rand/v2"
	"net"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/mnightingale/rapidyenc"
	"vyse/usenet/internal/testsupport/segments"
)

const writeChunk = 32 * 1024

type Config struct {
	Articles map[string][]byte
	RTT time.Duration
	Jitter time.Duration
	BandwidthPerConn int64
	AggregateBandwidth int64
	ArticleSize int
	Missing map[string]struct{}
	RequireAuth bool
	CutAfter map[string]int
}

type Counters struct {
	Conns        int64
	Stats        int64
	StatMisses   int64
	Bodies       int64
	BytesWritten int64
	PeakInflight int64
	UnknownCmds  int64
}

type Server struct {
	cfg     Config
	ln      net.Listener
	article []byte

	wg     sync.WaitGroup
	closed atomic.Bool

	aggMu   sync.Mutex
	aggNext time.Time

	conns        atomic.Int64
	stats        atomic.Int64
	statMisses   atomic.Int64
	bodies       atomic.Int64
	bytesWritten atomic.Int64
	peakInflight atomic.Int64
	unknownCmds  atomic.Int64
}

func New(cfg Config) (*Server, error) {
	if cfg.ArticleSize <= 0 {
		cfg.ArticleSize = 750 * 1024
	}

	article, err := encodeArticle(cfg.ArticleSize)
	if err != nil {
		return nil, fmt.Errorf("nntpserver: encode article: %w", err)
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, fmt.Errorf("nntpserver: listen: %w", err)
	}

	s := &Server{cfg: cfg, ln: ln, article: article}
	s.wg.Add(1)
	go s.acceptLoop()
	return s, nil
}

func encodeArticle(size int) ([]byte, error) {
	payload := segments.Payload(0, size)

	var buf bytes.Buffer
	enc, err := rapidyenc.NewEncoder(&buf, rapidyenc.Meta{
		FileName:   "altmount-bench.bin",
		FileSize:   int64(size),
		PartNumber: 1,
		TotalParts: 1,
		Offset:     0,
		PartSize:   int64(size),
	})
	if err != nil {
		return nil, err
	}
	if _, err := enc.Write(payload); err != nil {
		return nil, err
	}
	if err := enc.Close(); err != nil {
		return nil, err
	}

	out := bytes.ReplaceAll(buf.Bytes(), []byte("\r\n."), []byte("\r\n.."))
	if len(out) > 0 && out[0] == '.' {
		out = append([]byte{'.'}, out...)
	}
	return out, nil
}

func (s *Server) Addr() string { return s.ln.Addr().String() }

func (s *Server) Dial(ctx context.Context) (net.Conn, error) {
	var d net.Dialer
	return d.DialContext(ctx, "tcp", s.Addr())
}

func (s *Server) Close() error {
	if !s.closed.CompareAndSwap(false, true) {
		return nil
	}
	err := s.ln.Close()
	s.wg.Wait()
	return err
}

func (s *Server) ResetPeakInflight() { s.peakInflight.Store(0) }

func (s *Server) Counters() Counters {
	return Counters{
		Conns:        s.conns.Load(),
		Stats:        s.stats.Load(),
		StatMisses:   s.statMisses.Load(),
		Bodies:       s.bodies.Load(),
		BytesWritten: s.bytesWritten.Load(),
		PeakInflight: s.peakInflight.Load(),
		UnknownCmds:  s.unknownCmds.Load(),
	}
}

func (s *Server) acceptLoop() {
	defer s.wg.Done()
	for {
		conn, err := s.ln.Accept()
		if err != nil {
			return
		}
		s.conns.Add(1)
		s.wg.Add(1)
		go func() {
			defer s.wg.Done()
			s.serve(conn)
		}()
	}
}

type response struct {
	head []byte
	body []byte
	cut  bool
}

func (s *Server) serve(conn net.Conn) {
	defer func() { _ = conn.Close() }()

	futures := make(chan chan response, 8192)

	var writerWG sync.WaitGroup
	writerWG.Add(1)
	go func() {
		defer writerWG.Done()
		s.writeLoop(conn, futures)
	}()

	defer func() {
		close(futures)
		writerWG.Wait()
	}()

	if _, err := conn.Write([]byte("200 altmount-bench ready\r\n")); err != nil {
		return
	}

	var inflight atomic.Int64
	authed := !s.cfg.RequireAuth
	r := bufio.NewReaderSize(conn, 64*1024)

	for {
		line, err := r.ReadString('\n')
		if err != nil {
			return
		}
		cmd := strings.TrimRight(line, "\r\n")
		if cmd == "" {
			continue
		}

		if imm, quit, handled := s.immediate(cmd, &authed); handled {
			fut := make(chan response, 1)
			fut <- response{head: imm}
			futures <- fut
			if quit {
				return
			}
			continue
		}

		fut := make(chan response, 1)
		futures <- fut

		n := inflight.Add(1)
		for {
			peak := s.peakInflight.Load()
			if n <= peak || s.peakInflight.CompareAndSwap(peak, n) {
				break
			}
		}

		go func(cmd string, fut chan response) {
			defer inflight.Add(-1)
			time.Sleep(s.latency())
			fut <- s.answer(cmd)
		}(cmd, fut)
	}
}

func (s *Server) immediate(cmd string, authed *bool) (reply []byte, quit, handled bool) {
	upper := strings.ToUpper(cmd)
	switch {
	case strings.HasPrefix(upper, "AUTHINFO USER"):
		return []byte("281 authenticated\r\n"), false, true
	case strings.HasPrefix(upper, "AUTHINFO PASS"):
		*authed = true
		return []byte("281 authenticated\r\n"), false, true
	case upper == "DATE":
		return []byte("111 20260101000000\r\n"), false, true
	case upper == "QUIT":
		return []byte("205 bye\r\n"), true, true
	case upper == "MODE READER":
		return []byte("200 reader\r\n"), false, true
	}
	return nil, false, false
}

func (s *Server) answer(cmd string) response {
	upper := strings.ToUpper(cmd)
	switch {
	case strings.HasPrefix(upper, "STAT "):
		id := messageID(cmd[len("STAT "):])
		if _, missing := s.cfg.Missing[id]; missing {
			s.stats.Add(1)
			s.statMisses.Add(1)
			return response{head: []byte("430 no such article\r\n")}
		}
		s.stats.Add(1)
		return response{head: fmt.Appendf(nil, "223 0 %s\r\n", id)}

	case strings.HasPrefix(upper, "BODY "):
		id := messageID(cmd[len("BODY "):])
		if _, missing := s.cfg.Missing[id]; missing {
			return response{head: []byte("430 no such article\r\n")}
		}
		s.bodies.Add(1)
		article := s.article
		if s.cfg.Articles != nil {
			var ok bool
			article, ok = s.cfg.Articles[id]
			if !ok {
				return response{head: []byte("430 no such article\r\n")}
			}
		}
		if n, cut := s.cfg.CutAfter[id]; cut {
			return response{head: fmt.Appendf(nil, "222 0 %s\r\n", id), body: article[:min(n, len(article))], cut: true}
		}
		return response{
			head: fmt.Appendf(nil, "222 0 %s\r\n", id),
			body: article,
		}

	default:
		s.unknownCmds.Add(1)
		return response{head: []byte("500 unknown command\r\n")}
	}
}

func (s *Server) writeLoop(conn net.Conn, futures <-chan chan response) {
	w := bufio.NewWriterSize(conn, writeChunk)
	for fut := range futures {
		resp, ok := <-fut
		if !ok {
			return
		}
		if _, err := w.Write(resp.head); err != nil {
			return
		}
		if resp.body != nil {
			if err := s.writeThrottled(w, resp.body); err != nil {
				return
			}
			if resp.cut {
				_ = w.Flush()
				conn.Close()
				return
			}
			if _, err := w.Write([]byte(".\r\n")); err != nil {
				return
			}
		}
		if len(futures) == 0 {
			if err := w.Flush(); err != nil {
				return
			}
		}
	}
	_ = w.Flush()
}

func (s *Server) reserveAggregate(n int) {
	if s.cfg.AggregateBandwidth <= 0 {
		return
	}
	d := time.Duration(float64(n) / float64(s.cfg.AggregateBandwidth) * float64(time.Second))

	s.aggMu.Lock()
	now := time.Now()
	if s.aggNext.Before(now) {
		s.aggNext = now
	}
	at := s.aggNext
	s.aggNext = s.aggNext.Add(d)
	s.aggMu.Unlock()

	if wait := time.Until(at); wait > 0 {
		time.Sleep(wait)
	}
}

func (s *Server) writeThrottled(w *bufio.Writer, body []byte) error {
	bw := s.cfg.BandwidthPerConn
	for off := 0; off < len(body); off += writeChunk {
		end := min(off+writeChunk, len(body))
		chunk := body[off:end]

		if bw > 0 || s.cfg.AggregateBandwidth > 0 {
			if err := w.Flush(); err != nil {
				return err
			}
		}
		if bw > 0 {
			time.Sleep(time.Duration(float64(len(chunk)) / float64(bw) * float64(time.Second)))
		}
		s.reserveAggregate(len(chunk))

		n, err := w.Write(chunk)
		s.bytesWritten.Add(int64(n))
		if err != nil {
			return err
		}
	}
	return nil
}

func messageID(arg string) string {
	return strings.Trim(strings.TrimSpace(arg), "<>")
}

func (s *Server) latency() time.Duration {
	d := s.cfg.RTT
	if s.cfg.Jitter > 0 {
		d += time.Duration(rand.Int64N(int64(2*s.cfg.Jitter))) - s.cfg.Jitter
	}
	if d < 0 {
		return 0
	}
	return d
}

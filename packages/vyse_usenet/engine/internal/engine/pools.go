package engine

import (
	"context"
	"errors"
	"io"
	"iter"
	"sort"
	"sync"
	"sync/atomic"

	"github.com/javi11/nntppool/v4"
)

type providerKey struct {
	host, username, password string
	tls                      bool
	allowPrivate             bool
}

var errProviderAuthentication = errors.New("Usenet provider authentication failed; check the addon credentials")
var errProviderQuota = errors.New("Usenet provider download quota exceeded")

type sharedProvider struct {
	client *nntppool.Client
	refs   int
	ready  chan struct{}
}
type providerPools struct {
	mu      sync.Mutex
	entries map[providerKey]*sharedProvider
}
type poolLease struct {
	trace        *startupTrace
	requestOnce  sync.Once
	metadataOnce sync.Once
	owner        *providerPools
	keys         []providerKey
	clients      []*nntppool.Client
	tiers        []int
	next         []atomic.Uint64
	once         sync.Once
	brokeMu    sync.Mutex
	broke      map[string]uint64
	brokeCount atomic.Int32
	source []int
	counts []providerCount
}

type providerCount struct{ articles, bytes, missing, errors atomic.Int64 }

type providerReport struct {
	Server   int     `json:"server"`
	Articles int64   `json:"articles"`
	Bytes    int64   `json:"bytes"`
	Missing  int64   `json:"missing"`
	Errors   int64   `json:"errors"`
	TTFBMs   float64 `json:"ttfbMs,omitempty"`
}

const maxBrokenArticles = 4096

func (p *providerPools) acquire(ctx context.Context, providers []nntppool.Provider, allowPrivate ...bool) (*poolLease, error) {
	return p.acquireForRequest(ctx, ctx, providers, nil, len(allowPrivate) > 0 && allowPrivate[0])
}

func (p *providerPools) acquireForRequest(lifetime, wait context.Context, providers []nntppool.Provider, priorities []int, allowPrivate bool) (*poolLease, error) {
	l := &poolLease{owner: p}
	seen := make(map[providerKey]bool)
	for i, provider := range providers {
		key := providerKey{provider.Host, provider.Auth.Username, provider.Auth.Password, provider.TLSConfig != nil, allowPrivate}
		if seen[key] {
			continue
		}
		seen[key] = true
		entry, err := p.acquireProvider(lifetime, wait, key, provider)
		if err != nil {
			l.Close()
			return nil, err
		}
		l.keys = append(l.keys, key)
		l.clients = append(l.clients, entry.client)
		l.source = append(l.source, i)
		tier := 0
		if i < len(priorities) {
			tier = priorities[i]
		}
		l.tiers = append(l.tiers, tier)
	}
	order := make([]int, len(l.clients))
	for i := range order {
		order[i] = i
	}
	sort.SliceStable(order, func(a, b int) bool { return l.tiers[order[a]] < l.tiers[order[b]] })
	clients, tiers, source := make([]*nntppool.Client, len(order)), make([]int, len(order)), make([]int, len(order))
	for i, j := range order {
		clients[i], tiers[i], source[i] = l.clients[j], l.tiers[j], l.source[j]
	}
	l.clients, l.tiers, l.source = clients, tiers, source
	l.next = make([]atomic.Uint64, len(l.clients))
	l.counts = make([]providerCount, len(l.clients))
	return l, nil
}

func (l *poolLease) count(ctx context.Context, index int, body *nntppool.ArticleBody, err error) {
	if index >= len(l.counts) {
		return
	}
	c := &l.counts[index]
	switch {
	case err == nil:
		c.articles.Add(1)
		if body != nil {
			c.bytes.Add(int64(body.BytesDecoded))
		}
	case ctx.Err() != nil:
	case errors.Is(err, nntppool.ErrArticleNotFound):
		c.missing.Add(1)
	default:
		c.errors.Add(1)
	}
}

func (l *poolLease) providerReports() []providerReport {
	if len(l.source) != len(l.clients) || len(l.counts) != len(l.clients) {
		return nil
	}
	reports := make([]providerReport, 0, len(l.clients))
	for i, client := range l.clients {
		c := &l.counts[i]
		report := providerReport{Server: l.source[i], Articles: c.articles.Load(), Bytes: c.bytes.Load(),
			Missing: c.missing.Load(), Errors: c.errors.Load()}
		if stats := client.Stats().Providers; len(stats) > 0 && stats[0].TTFB > 0 {
			report.TTFBMs = float64(stats[0].TTFB.Microseconds()) / 1000
		}
		reports = append(reports, report)
	}
	return reports
}

func (p *providerPools) acquireProvider(lifetime, wait context.Context, key providerKey, provider nntppool.Provider) (*sharedProvider, error) {
	for {
		if err := wait.Err(); err != nil {
			return nil, err
		}
		p.mu.Lock()
		if p.entries == nil {
			p.entries = make(map[providerKey]*sharedProvider)
		}
		entry := p.entries[key]
		if entry != nil && entry.ready != nil {
			ready := entry.ready
			p.mu.Unlock()
			select {
			case <-ready:
				continue
			case <-wait.Done():
				return nil, wait.Err()
			}
		}
		if entry != nil {
			entry.refs++
			p.mu.Unlock()
			return entry, nil
		}
		entry = &sharedProvider{ready: make(chan struct{}), refs: 1}
		p.entries[key] = entry
		p.mu.Unlock()
		client, err := nntppool.NewClient(lifetime, []nntppool.Provider{provider}, nntppool.WithStatProbe(false))
		p.mu.Lock()
		entry.client = client
		close(entry.ready)
		entry.ready = nil
		if err != nil {
			delete(p.entries, key)
		}
		p.mu.Unlock()
		return entry, err
	}
}

func (p *providerPools) release(keys []providerKey) {
	closing := make(map[providerKey]*sharedProvider)
	p.mu.Lock()
	for _, key := range keys {
		entry := p.entries[key]
		entry.refs--
		if entry.refs == 0 {
			entry.ready = make(chan struct{})
			closing[key] = entry
		}
	}
	p.mu.Unlock()
	for key, entry := range closing {
		entry.client.Close()
		p.mu.Lock()
		delete(p.entries, key)
		close(entry.ready)
		p.mu.Unlock()
	}
}
func (l *poolLease) Close() error {
	l.once.Do(func() { l.owner.release(l.keys) })
	return nil
}

type providerWriter struct {
	mu                sync.Mutex
	w                 io.Writer
	meta              []func(nntppool.YEncMeta)
	sealed, committed bool
}

func (w *providerWriter) Write(b []byte) (int, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.sealed {
		return len(b), nil
	}
	w.committed = true
	return w.w.Write(b)
}
func (w *providerWriter) metadata(m nntppool.YEncMeta) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.sealed {
		return
	}
	w.committed = true
	for _, f := range w.meta {
		f(m)
	}
}
func (l *poolLease) firstClient() int { return l.pick(0, l.tierEnd(0)) }

func (l *poolLease) tierEnd(from int) int {
	end := from + 1
	for end < len(l.clients) && l.tiers[end] == l.tiers[from] {
		end++
	}
	return end
}

func (l *poolLease) pick(from, to int) int {
	if to-from <= 1 {
		return from
	}
	cumulative := make([]int, to-from)
	total := 0
	for i, client := range l.clients[from:to] {
		for _, provider := range client.Stats().Providers {
			if !provider.QuotaExceeded {
				total += max(1, provider.AvailableSlots)
			}
		}
		cumulative[i] = total
	}
	if total == 0 {
		return from
	}
	slot := int(l.next[from].Add(1) % uint64(total))
	return from + sort.SearchInts(cumulative, slot+1)
}

func (l *poolLease) order() iter.Seq[int] {
	return func(yield func(int) bool) {
		for from := 0; from < len(l.clients); {
			to := l.tierEnd(from)
			start := l.pick(from, to)
			for i := range to - from {
				if !yield(from + (start-from+i)%(to-from)) {
					return
				}
			}
			from = to
		}
	}
}

func (l *poolLease) attempts(id string) iter.Seq[int] {
	broke := l.brokenBy(id)
	if broke == 0 {
		return l.order()
	}
	return func(yield func(int) bool) {
		for index := range l.order() {
			if broke&(1<<index) == 0 && !yield(index) {
				return
			}
		}
		for index := range l.clients {
			if broke&(1<<index) != 0 && !yield(index) {
				return
			}
		}
	}
}

func (l *poolLease) brokenBy(id string) uint64 {
	if l.brokeCount.Load() == 0 {
		return 0
	}
	l.brokeMu.Lock()
	defer l.brokeMu.Unlock()
	return l.broke[id]
}

func (l *poolLease) markBroken(id string, index int) {
	if index >= 64 {
		return
	}
	l.brokeMu.Lock()
	defer l.brokeMu.Unlock()
	if _, known := l.broke[id]; !known {
		if len(l.broke) >= maxBrokenArticles {
			return
		}
		if l.broke == nil {
			l.broke = make(map[string]uint64)
		}
		l.brokeCount.Add(1)
	}
	l.broke[id] |= 1 << index
}

func (l *poolLease) forgetBroken(id string) {
	if l.brokeCount.Load() == 0 {
		return
	}
	l.brokeMu.Lock()
	defer l.brokeMu.Unlock()
	if _, known := l.broke[id]; known {
		delete(l.broke, id)
		l.brokeCount.Add(-1)
	}
}

func (l *poolLease) body(ctx context.Context, id string, out io.Writer, priority bool, meta ...func(nntppool.YEncMeta)) (*nntppool.ArticleBody, error) {
	var failures []error
	allMissing := true
	allAuth, allQuota := true, true
	allPrivate := true
	for index := range l.attempts(id) {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		client := l.clients[index]
		l.requestOnce.Do(func() { l.trace.mark("first_nntp_request") })
		observedMeta := func(m nntppool.YEncMeta) {
			l.metadataOnce.Do(func() { l.trace.mark("first_nntp_metadata") })
			for _, callback := range meta {
				callback(m)
			}
		}
		writer := &providerWriter{w: out, meta: []func(nntppool.YEncMeta){observedMeta}}
		var body *nntppool.ArticleBody
		var err error
		if priority {
			body, err = client.BodyStreamPriority(ctx, id, writer, writer.metadata)
		} else {
			body, err = client.BodyStream(ctx, id, writer, writer.metadata)
		}
		writer.mu.Lock()
		writer.sealed = true
		committed := writer.committed
		writer.mu.Unlock()
		l.count(ctx, index, body, err)
		if err == nil || committed {
			if err == nil {
				l.forgetBroken(id)
			} else if ctx.Err() == nil {
				l.markBroken(id, index)
			}
			return body, err
		}
		allMissing = allMissing && errors.Is(err, nntppool.ErrArticleNotFound)
		allAuth = allAuth && (errors.Is(err, nntppool.ErrAuthRejected) || errors.Is(err, nntppool.ErrAuthRequired))
		allQuota = allQuota && errors.Is(err, nntppool.ErrQuotaExceeded)
		allPrivate = allPrivate && errors.Is(err, errPrivateNetwork)
		failures = append(failures, err)
	}
	if allMissing {
		return nil, nntppool.ErrArticleNotFound
	}
	if allPrivate {
		return nil, errPrivateNetwork
	}
	if allAuth {
		return nil, errProviderAuthentication
	}
	if allQuota {
		return nil, errProviderQuota
	}
	var transient []error
	for _, err := range failures {
		if !errors.Is(err, nntppool.ErrArticleNotFound) {
			transient = append(transient, err)
		}
	}
	return nil, errors.Join(transient...)
}
func (l *poolLease) BodyStream(ctx context.Context, id string, w io.Writer, meta ...func(nntppool.YEncMeta)) (*nntppool.ArticleBody, error) {
	return l.body(ctx, id, w, false, meta...)
}
func (l *poolLease) BodyStreamPriority(ctx context.Context, id string, w io.Writer, meta ...func(nntppool.YEncMeta)) (*nntppool.ArticleBody, error) {
	return l.body(ctx, id, w, true, meta...)
}

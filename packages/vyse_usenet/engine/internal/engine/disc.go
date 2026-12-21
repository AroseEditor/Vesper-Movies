package engine

import (
	"context"
	"errors"
	"fmt"
	"html"
	"io"
	"regexp"
	"sort"
	"strings"
	"sync"
)

var discFileRE = regexp.MustCompile(`(?i)^(.*/)?(BDMV/(?:PLAYLIST/[^/]+\.mpls|CLIPINF/[^/]+\.clpi|STREAM/[^/]+\.m2ts))$`)

func discPath(name string) (root, rel string, ok bool) {
	m := discFileRE.FindStringSubmatch(name)
	if m == nil {
		return "", "", false
	}
	return m[1], m[2], true
}

func isDiscClip(rel string) bool { return strings.EqualFold(pathExtension(rel), ".m2ts") }

type discFiles struct {
	mu    sync.Mutex
	files map[string]*Content
	lazy  map[string]lazyDiscFile
	small map[string][]byte
	rest  func(ctx context.Context, add func(name string, c *Content)) error
	once  sync.Once
	done  chan struct{}
	err   error
}

type lazyDiscFile struct {
	name string
	open func(context.Context) (*Content, []byte, error)
}

func newDiscFiles() *discFiles {
	return &discFiles{files: map[string]*Content{}, lazy: map[string]lazyDiscFile{}, small: map[string][]byte{}, done: make(chan struct{})}
}

func (d *discFiles) addLazy(name string, open func(context.Context) (*Content, []byte, error)) {
	_, rel, ok := discPath(name)
	if !ok {
		return
	}
	key := strings.ToLower(rel)
	d.mu.Lock()
	if _, seen := d.files[key]; !seen {
		d.lazy[key] = lazyDiscFile{name, open}
	}
	d.mu.Unlock()
}

func (d *discFiles) add(name string, c *Content) {
	_, rel, ok := discPath(name)
	if !ok {
		return
	}
	key := strings.ToLower(rel)
	d.mu.Lock()
	if _, seen := d.files[key]; !seen {
		d.files[key] = c
	}
	d.mu.Unlock()
}

func (d *discFiles) start(ctx context.Context) {
	d.once.Do(func() {
		go d.warm(ctx)
		if d.rest == nil {
			close(d.done)
			return
		}
		go func() {
			defer close(d.done)
			err := d.rest(ctx, d.add)
			d.mu.Lock()
			d.err = err
			d.mu.Unlock()
		}()
	})
}

func (d *discFiles) warm(ctx context.Context) {
	read := func() {
		for _, rel := range d.unreadPlaylists() {
			if ctx.Err() != nil {
				return
			}
			_, _, _ = d.lookup(ctx, ctx, rel)
		}
	}
	read()
	select {
	case <-d.done:
		read()
	case <-ctx.Done():
	}
}

func (d *discFiles) unreadPlaylists() []string {
	d.mu.Lock()
	defer d.mu.Unlock()
	var keys []string
	for key := range d.files {
		if _, read := d.small[key]; !read && strings.HasPrefix(key, "bdmv/playlist/") {
			keys = append(keys, key)
		}
	}
	for key := range d.lazy {
		_, read := d.small[key]
		if _, mapped := d.files[key]; !mapped && !read && strings.HasPrefix(key, "bdmv/playlist/") {
			keys = append(keys, key)
		}
	}
	sort.Strings(keys)
	return keys
}

func (d *discFiles) isRead(rel string) bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	_, ok := d.small[strings.ToLower(rel)]
	return ok
}

func (d *discFiles) get(rel string) *Content {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.files[strings.ToLower(rel)]
}

func (d *discFiles) lookup(ctx, session context.Context, rel string) (*Content, []byte, error) {
	key := strings.ToLower(rel)
	d.mu.Lock()
	b, cached := d.small[key]
	d.mu.Unlock()
	if cached {
		return nil, b, nil
	}
	c, err := d.find(ctx, session, key)
	if err != nil || c == nil || isDiscClip(rel) {
		if c == nil && err == nil {
			d.mu.Lock()
			b, cached = d.small[key]
			d.mu.Unlock()
			if cached {
				return nil, b, nil
			}
		}
		return c, nil, err
	}
	r := c.Reader(ctx, 0)
	defer r.Close()
	b, err = io.ReadAll(io.LimitReader(r, maxClipInfoBytes+1))
	if err != nil {
		return nil, nil, err
	}
	d.mu.Lock()
	d.small[key] = b
	d.mu.Unlock()
	return nil, b, nil
}

func (d *discFiles) find(ctx, session context.Context, key string) (*Content, error) {
	if c := d.get(key); c != nil {
		return c, nil
	}
	d.mu.Lock()
	lazy, ok := d.lazy[key]
	d.mu.Unlock()
	if ok {
		c, b, err := lazy.open(ctx)
		if err != nil || (c == nil && b == nil) {
			return nil, err
		}
		d.mu.Lock()
		defer d.mu.Unlock()
		if b != nil {
			d.small[key] = b
			return nil, nil
		}
		if kept := d.files[key]; kept != nil {
			return kept, nil
		}
		d.files[key] = c
		return c, nil
	}
	d.start(session)
	select {
	case <-d.done:
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	if c := d.get(key); c != nil {
		return c, nil
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.err != nil && !errors.Is(d.err, context.Canceled) {
		return nil, fmt.Errorf("finding %s: %w", key, d.err)
	}
	return nil, nil
}

func (d *discFiles) playlists(ctx, session context.Context) ([]string, error) {
	names := d.playlistNames()
	if len(names) == 0 {
		d.start(session)
		select {
		case <-d.done:
		case <-ctx.Done():
			return nil, ctx.Err()
		}
		names = d.playlistNames()
	}
	return names, nil
}

func (d *discFiles) playlistNames() []string {
	d.mu.Lock()
	defer d.mu.Unlock()
	var names []string
	for key, c := range d.files {
		if strings.HasPrefix(key, "bdmv/playlist/") {
			names = append(names, c.Name[strings.LastIndexByte(c.Name, '/')+1:])
		}
	}
	for key, f := range d.lazy {
		if _, mapped := d.files[key]; !mapped && strings.HasPrefix(key, "bdmv/playlist/") {
			names = append(names, f.name[strings.LastIndexByte(f.name, '/')+1:])
		}
	}
	sort.Strings(names)
	return names
}

func discListing(names []string) string {
	var b strings.Builder
	b.WriteString("<html><head><title>BDMV/PLAYLIST</title></head><body>\n")
	for _, n := range names {
		fmt.Fprintf(&b, "<a href=\"%s\">%s</a><br>\n", html.EscapeString(n), html.EscapeString(n))
	}
	b.WriteString("</body></html>\n")
	return b.String()
}

func discFor(c *Content, seen map[string]*Content) *discFiles {
	root, _, ok := discPath(c.Name)
	if !ok || !isDiscClip(c.Name) {
		return nil
	}
	d := newDiscFiles()
	d.add(c.Name, c)
	lower := strings.ToLower(root)
	for name, file := range seen {
		if r, _, ok := discPath(name); ok && strings.ToLower(r) == lower {
			d.add(file.Name, file)
		}
	}
	return d
}

func keepDiscFile(seen map[string]*Content, c *Content, b rarBlock) {
	_, rel, ok := discPath(c.Name)
	if !ok || b.crypt != nil || (!isDiscClip(rel) && c.Size > maxClipInfoBytes) {
		return
	}
	seen[strings.ToLower(c.Name)] = c
}

func skipEntry(ctx context.Context, cursor *rarCursor, c *Content, b rarBlock) (bool, error) {
	if !b.after {
		return false, nil
	}
	resume := *cursor
	last, skipped, err := cursor.skipToLastPart(ctx, b.name, b.unpacked)
	if err == nil && skipped && resume.unordered && last.length > 0 && last.length < c.payloadSize() {
		last.start = c.payloadSize() - last.length
		c.tail = &last
	}
	if err == nil && !skipped {
		skipped, err = cursor.skipToPredictedEnd(ctx, b, c.payloadSize())
	}
	if err == nil && skipped {
		c.cursor = &resume
	}
	return skipped, err
}

func walkRest(cur rarCursor, selected *Content, first rarBlock) func(context.Context, func(string, *Content)) error {
	feature := &Content{Name: selected.Name, Size: selected.Size, cursor: &cur, complete: !first.after,
		parts: []extent{selected.parts[0]}, padded: selected.padded}
	root, _, _ := discPath(selected.Name)
	return func(ctx context.Context, add func(string, *Content)) error {
		if skipped, err := skipEntry(ctx, &cur, feature, first); err != nil {
			return err
		} else if !skipped {
			if err := feature.extend(ctx, -1); err != nil {
				return err
			}
		}
		for {
			b, f, err := cur.next(ctx)
			if err == io.EOF {
				return nil
			}
			if err != nil {
				return err
			}
			if b.before {
				return errors.New("RAR entry starts with a missing continuation")
			}
			if b.directory {
				continue
			}
			c := &Content{Name: b.name, Size: b.unpacked, cursor: &cur, complete: !b.after, parts: []extent{{f, b.data, b.packed, 0}}, padded: b.crypt != nil}
			if c.Size < 0 || b.packed > c.payloadSize() || (c.complete && b.packed != c.payloadSize()) {
				return errors.New("invalid stored RAR file size")
			}
			seen := map[string]*Content{}
			if skipped, err := skipEntry(ctx, &cur, c, b); err != nil {
				return err
			} else if !skipped {
				if err := c.extend(ctx, -1); err != nil {
					return err
				}
			}
			keepDiscFile(seen, c, b)
			for _, file := range seen {
				if r, _, _ := discPath(file.Name); strings.EqualFold(r, root) {
					add(file.Name, file)
				}
			}
		}
	}
}

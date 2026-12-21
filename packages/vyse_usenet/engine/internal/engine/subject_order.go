package engine

import (
	"bytes"
	"context"
	"fmt"
	"strconv"
	"strings"
	"sync"
)

const (
	subjectOrderMinVolumes = 16
	subjectOrderSamples    = 16
)

type subjectOrderedVolume struct {
	name string
	set  string
}

var unorderedSets = struct {
	sync.Mutex
	keys map[string]struct{}
}{keys: map[string]struct{}{}}

func rememberUnorderedSet(key string) {
	unorderedSets.Lock()
	defer unorderedSets.Unlock()
	if len(unorderedSets.keys) >= 256 {
		clear(unorderedSets.keys)
	}
	unorderedSets.keys[key] = struct{}{}
}

func unorderedSet(key string) bool {
	unorderedSets.Lock()
	defer unorderedSets.Unlock()
	_, ok := unorderedSets.keys[key]
	return ok
}

func recoveredName(f *File) string {
	f.mu.RLock()
	defer f.mu.RUnlock()
	return f.recoveredName
}

func articleCount(f *File) int {
	if f.cached != nil {
		return f.cached.record.Count
	}
	f.mu.RLock()
	defer f.mu.RUnlock()
	return len(f.segments)
}

func subjectOrdered7zVolumes(ctx context.Context, files []*File) ([]*File, bool) {
	n := len(files)
	if n < subjectOrderMinVolumes {
		return nil, false
	}
	m := sevenZipVolumeName.FindStringSubmatch(recoveredName(files[0]))
	if m == nil {
		return nil, false
	}
	stem, digits := m[1], len(m[2])
	if number, err := strconv.Atoi(m[2]); err != nil || number != 1 {
		return nil, false
	}
	key := fmt.Sprintf("%s/%d", strings.ToLower(stem), n)
	if unorderedSet(key) {
		return nil, false
	}
	articles := articleCount(files[0])
	for k, f := range files {
		f.mu.RLock()
		damaged := f.damaged != nil
		f.mu.RUnlock()
		count := articleCount(f)
		if damaged || f.order <= 0 || f.order != files[0].order+k || count <= 0 || count > articles ||
			(k < n-1 && count != articles) {
			return nil, false
		}
	}
	want := func(k int) string { return fmt.Sprintf("%s.7z.%0*d", stem, digits, k+1) }
	for k, f := range files {
		if name := recoveredName(f); name != "" && !strings.EqualFold(name, want(k)) {
			return nil, false
		}
	}
	sample := map[int]bool{1: true, n - 2: true, n - 1: true}
	for k := 1; k < subjectOrderSamples; k++ {
		sample[k*(n-1)/subjectOrderSamples] = true
	}
	delete(sample, 0)
	heads := make(map[int][]byte, len(sample))
	errs := make(map[int]error, len(sample))
	var mu sync.Mutex
	var wg sync.WaitGroup
	limit := make(chan struct{}, 8)
	for k := range sample {
		wg.Add(1)
		limit <- struct{}{}
		go func() {
			defer wg.Done()
			defer func() { <-limit }()
			head, err := sniff(ctx, files[k])
			mu.Lock()
			heads[k], errs[k] = head, err
			mu.Unlock()
		}()
	}
	wg.Wait()
	for k := range sample {
		if errs[k] != nil || bytes.HasPrefix(heads[k], []byte("PAR2\x00PKT")) ||
			!strings.EqualFold(recoveredName(files[k]), want(k)) {
			return nil, false
		}
	}
	for k, f := range files {
		f.mu.Lock()
		f.expected = &subjectOrderedVolume{name: want(k), set: key}
		f.mu.Unlock()
	}
	return files, true
}

func volumeOrderError(f *File) error {
	f.mu.RLock()
	want, got := f.expected, f.recoveredName
	f.mu.RUnlock()
	if want == nil || strings.EqualFold(got, want.name) {
		return nil
	}
	rememberUnorderedSet(want.set)
	return err7zVolumeOrder
}

func forgetSubjectOrder(files []*File) {
	for _, f := range files {
		f.mu.Lock()
		f.expected = nil
		f.mu.Unlock()
	}
}

package segments

import (
	"fmt"
)

const MessageIDPrefix = "altmount-test-seg-"

func MessageID(i int) string {
	return fmt.Sprintf("%s%06d@fake", MessageIDPrefix, i)
}

func Payload(i, size int) []byte {
	if size <= 0 {
		return nil
	}
	out := make([]byte, size)
	header := fmt.Sprintf("seg-%06d", i)
	copy(out, header)
	fill := byte((i % 251) + 1)
	for j := len(header); j < size; j++ {
		out[j] = fill
	}
	return out
}

func FileBytes(n, size int) []byte {
	if n <= 0 || size <= 0 {
		return nil
	}
	out := make([]byte, 0, n*size)
	for i := 0; i < n; i++ {
		out = append(out, Payload(i, size)...)
	}
	return out
}

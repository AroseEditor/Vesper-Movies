package engine

import (
	"context"
	"errors"
	"io"
)

var errBlankContent = errors.New("Usenet release holds no video data")

const blankProbeBytes = 64 << 10

func checkBlankContent(ctx context.Context, c *Content) error {
	if !isVideo(c.Name) || c.Size <= 0 {
		return nil
	}
	r := c.Reader(ctx, 0)
	r.probe = true
	defer r.Close()
	head := make([]byte, min(c.Size, blankProbeBytes))
	if _, err := io.ReadFull(r, head); err != nil {
		return ctx.Err()
	}
	for _, b := range head {
		if b != 0 {
			return nil
		}
	}
	return errBlankContent
}

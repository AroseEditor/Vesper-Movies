//go:build !cgo

package main

import "errors"

func newDecoder() (decoder, error) { return nil, errors.New("built without cgo") }

func openOutput(rate, channels int) (output, string, error) {
	return nil, "", errors.New("built without cgo")
}

package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"unsafe"

	torrserverkit "github.com/ayman708-UX/torrserver_flutter/tool/go-shim"
	"vyse/usenet/capi"
)

func init() {
	capi.SharedRuntime = true
}

//export TorrServerStart
func TorrServerStart(port C.int, dataDir *C.char, ip *C.char) *C.char {
	return result(torrserverkit.StartServerOn(int(port), C.GoString(dataDir), C.GoString(ip)))
}

//export TorrServerStop
func TorrServerStop() *C.char {
	return result(torrserverkit.StopServer())
}

//export TorrServerIsRunning
func TorrServerIsRunning() C.int {
	if torrserverkit.IsRunning() {
		return 1
	}
	return 0
}

//export TorrServerFree
func TorrServerFree(p *C.char) {
	C.free(unsafe.Pointer(p))
}

func result(err string) *C.char {
	if err == "" {
		return nil
	}
	return C.CString(err)
}

func main() {}

//go:build darwin

package main

/*
#cgo CFLAGS: -fobjc-arc -mmacosx-version-min=13.0
#cgo LDFLAGS: -framework Cocoa -framework WebKit -mmacosx-version-min=13.0
#include <stdlib.h>
int privvyRun(const char *startURL, const char *rulesJSON, const char *version, const void *icon, int iconLen);
*/
import "C"

import (
	_ "embed"
	"errors"
	"unsafe"
)

//go:embed assets/app-icon-1024.png
var appIcon []byte

func run(start, rules string) error {
	cs, cr, cv := C.CString(start), C.CString(rules), C.CString(version)
	defer C.free(unsafe.Pointer(cs))
	defer C.free(unsafe.Pointer(cr))
	defer C.free(unsafe.Pointer(cv))
	ci := C.CBytes(appIcon)
	defer C.free(ci)
	if C.privvyRun(cs, cr, cv, ci, C.int(len(appIcon))) != 0 {
		return errors.New("could not open the browser window")
	}
	return nil
}

// privvyNormalize is called by the window when you press Enter in the address bar.
//
//export privvyNormalize
func privvyNormalize(in *C.char) *C.char {
	return C.CString(normalize(C.GoString(in)))
}

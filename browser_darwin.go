//go:build darwin

package main

/*
#cgo CFLAGS: -fobjc-arc -mmacosx-version-min=13.0
#cgo LDFLAGS: -framework Cocoa -framework WebKit -framework Network -mmacosx-version-min=13.0
#include <stdlib.h>
int privvyRun(const char *startURL, const char *rulesJSON, const char *version, const void *icon, int iconLen, const char *proxyHost, const char *proxyPort);
int privvyWorkspace(const char *stateURL, const char *rulesJSON, const void *icon, int iconLen);
int privvySnapshot(const char *url, const char *rulesJSON, int width, int height, int fullPage, int waitMs, int timeoutMs,
                   const char *pngPath, const char *jsonPath, const char *proxyHost, const char *proxyPort, int mobileUA, const char *stepsJSON);
*/
import "C"

import (
	_ "embed"
	"errors"
	"net/url"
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
	host, port := "", ""
	if u, err := url.Parse(proxyURL); err == nil && proxyURL != "" {
		host, port = u.Hostname(), u.Port()
	}
	ch, cp := C.CString(host), C.CString(port)
	defer C.free(unsafe.Pointer(ch))
	defer C.free(unsafe.Pointer(cp))
	switch C.privvyRun(cs, cr, cv, ci, C.int(len(appIcon)), ch, cp) {
	case 0:
	case 2:
		return errors.New("browsing through a proxy needs macOS 14 (Sonoma) or later")
	default:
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

func snapshot(o snapshotOptions, start, rules string) error {
	host, port := "", ""
	if u, err := url.Parse(proxyURL); err == nil && proxyURL != "" {
		host, port = u.Hostname(), u.Port()
	}
	cs, cr, cp, cj, ch, cpo, cst := C.CString(start), C.CString(rules), C.CString(o.png), C.CString(o.report), C.CString(host), C.CString(port), C.CString(o.steps)
	for _, p := range []*C.char{cs, cr, cp, cj, ch, cpo, cst} {
		defer C.free(unsafe.Pointer(p))
	}
	b := func(v bool) C.int {
		if v {
			return 1
		}
		return 0
	}
	switch C.privvySnapshot(cs, cr, C.int(o.width), C.int(o.height), b(o.fullPage), C.int(o.wait), C.int(o.timeout), cp, cj, ch, cpo, b(o.mobile), cst) {
	case 0:
		return nil
	case 2:
		return errors.New("browsing through a proxy needs macOS 14 (Sonoma) or later")
	default:
		return errors.New("snapshot failed")
	}
}

func workspace(stateURL string) error {
	cu := C.CString(stateURL)
	defer C.free(unsafe.Pointer(cu))
	cr := C.CString(blockRulesJSON()) // private tabs block trackers like any privvy window
	defer C.free(unsafe.Pointer(cr))
	ci := C.CBytes(appIcon)
	defer C.free(ci)
	if C.privvyWorkspace(cu, cr, ci, C.int(len(appIcon))) != 0 {
		return errors.New("could not open the workspace")
	}
	return nil
}

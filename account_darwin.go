package main

/*
#include <stdlib.h>
*/
import "C"
import (
	"strings"
	"time"
)

// privvyAccountInfo gives the Objective-C side the account, tab-separated:
// signedIn ("1" or ""), plan, email, the localplace to run ("" if none).
//
//export privvyAccountInfo
func privvyAccountInfo() *C.char {
	in, plan, email, launch := accountInfo(time.Now())
	s := ""
	if in {
		s = "1"
	}
	return C.CString(strings.Join([]string{s, plan, email, launch}, "\t"))
}

package main

/*
#include <stdlib.h>
void privvyControl(long long rid, const char *json);
void privvySetControl(int on);
*/
import "C"
import "unsafe"

const controlSupported = true

func controlSend(id int64, cmd string) {
	cs := C.CString(cmd)
	defer C.free(unsafe.Pointer(cs))
	C.privvyControl(C.longlong(id), cs)
}

func controlOn() { C.privvySetControl(1) }

// privvyControlDone is the window's answer to a command.
//
//export privvyControlDone
func privvyControlDone(id C.longlong, result *C.char) { controlDone(int64(id), C.GoString(result)) }

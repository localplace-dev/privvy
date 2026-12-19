package main

/*
#include <stdlib.h>
*/
import "C"

// privvyLook is the look the window should use: space, classic or classic-dark.
//
//export privvyLook
func privvyLook() *C.char { return C.CString(currentLook()) }

// privvySetLook saves the look picked in privvy's View menu.
//
//export privvySetLook
func privvySetLook(t *C.char) { saveLook(C.GoString(t)) }

package main

/*
#include <stdlib.h>
*/
import "C"

// privvyPanelURL gives the window localplace's sidebar for a port ("" if none).
//
//export privvyPanelURL
func privvyPanelURL(port C.int) *C.char { return C.CString(panelURL(int(port))) }

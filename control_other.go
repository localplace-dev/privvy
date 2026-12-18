//go:build !darwin

package main

// Agents drive privvy on macOS so far; Windows is next.
const controlSupported = false

func controlSend(id int64, cmd string) { controlDone(id, `{"error":"not on this system yet"}`) }

func controlOn() {}

//go:build windows

package main

// The account button on Windows: top right of the toolbar, like on macOS.
// Signed out it says "Sign in" and opens localplace's sign-in box; signed in
// it shows the plan and a menu (Open localplace, Sign out). privvy only reads
// what localplace saved; signing in and out happens in localplace.

import (
	"os/exec"
	"syscall"
	"time"
	"unsafe"
)

var (
	pTrackPopupMenu = user32.NewProc("TrackPopupMenu")
	pDestroyMenu    = user32.NewProc("DestroyMenu")
	pGetWindowRect  = user32.NewProc("GetWindowRect")
)

const (
	idAccount = 300 + iota
	idAccountOpen
	idAccountSignOut
	idAccountWho
)

const (
	mfGrayed       = 0x0001
	tpmReturnCmd   = 0x0100
	tpmRightAlign  = 0x0008
	createNoWindow = 0x08000000
	wmActivate     = 0x0006
)

// runLocalplace starts localplace without a console window flashing up.
func runLocalplace(path string, wait bool, args ...string) error {
	cmd := exec.Command(path, args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: createNoWindow}
	if wait {
		return cmd.Run()
	}
	if err := cmd.Start(); err != nil {
		return err
	}
	go cmd.Wait()
	return nil
}

// refreshAccount puts the current account on the button.
func (a *app) refreshAccount() {
	if a.account == 0 {
		return
	}
	label, _, _ := accountLabel(time.Now())
	pSetWindowTextW.Call(a.account, uintptr(unsafe.Pointer(u16(label))))
}

func (a *app) accountClick() {
	in, plan, email, launch := accountInfo(time.Now())
	switch {
	case launch == "":
		a.web.Navigate("https://localplace.dev/")
		return
	case !in:
		if runLocalplace(launch, false, "app", "--signin") != nil {
			a.info("localplace", "Could not open localplace to sign in.")
		}
		return
	}
	m, _, _ := pCreatePopupMenu.Call()
	defer pDestroyMenu.Call(m)
	who := "Signed in as " + email
	if email == "" {
		who = "Signed in"
	}
	pAppendMenuW.Call(m, mfString|mfGrayed, idAccountWho, uintptr(unsafe.Pointer(u16(who+" ("+plan+")"))))
	pAppendMenuW.Call(m, mfSeparator, 0, 0)
	pAppendMenuW.Call(m, mfString, idAccountOpen, uintptr(unsafe.Pointer(u16("Open localplace"))))
	pAppendMenuW.Call(m, mfString, idAccountSignOut, uintptr(unsafe.Pointer(u16("Sign out"))))
	var r rect
	pGetWindowRect.Call(a.account, uintptr(unsafe.Pointer(&r)))
	cmd, _, _ := pTrackPopupMenu.Call(m, tpmReturnCmd|tpmRightAlign, uintptr(r.right), uintptr(r.bottom), 0, a.hwnd, 0)
	switch cmd {
	case idAccountOpen:
		_ = runLocalplace(launch, false, "app")
	case idAccountSignOut:
		_ = runLocalplace(launch, true, "logout")
		a.refreshAccount()
	}
}

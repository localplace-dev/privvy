//go:build windows

package main

// The Windows window: a plain Win32 frame with a toolbar, and Microsoft's
// Edge engine (WebView2, already installed on Windows 10/11) for the page.
//
// Privacy: the browser profile lives in a fresh temp folder that is deleted
// when privvy quits, so nothing carries over between runs. Trackers are blocked
// by answering their requests with 403 before they leave the machine.

import (
	_ "embed"
	"errors"
	"fmt"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
	"privvy.dev/internal/webview2/edge"
)

//go:embed assets/app-icon.ico
var appIconICO []byte

var (
	user32   = windows.NewLazySystemDLL("user32.dll")
	gdi32    = windows.NewLazySystemDLL("gdi32.dll")
	kernel32 = windows.NewLazySystemDLL("kernel32.dll")

	pRegisterClassExW  = user32.NewProc("RegisterClassExW")
	pCreateWindowExW   = user32.NewProc("CreateWindowExW")
	pDefWindowProcW    = user32.NewProc("DefWindowProcW")
	pCallWindowProcW   = user32.NewProc("CallWindowProcW")
	pSetWindowLongPtrW = user32.NewProc("SetWindowLongPtrW")
	pGetMessageW       = user32.NewProc("GetMessageW")
	pTranslateMessage  = user32.NewProc("TranslateMessage")
	pDispatchMessageW  = user32.NewProc("DispatchMessageW")
	pIsDialogMessageW  = user32.NewProc("IsDialogMessageW")
	pPostQuitMessage   = user32.NewProc("PostQuitMessage")
	pShowWindow        = user32.NewProc("ShowWindow")
	pUpdateWindow      = user32.NewProc("UpdateWindow")
	pMoveWindow        = user32.NewProc("MoveWindow")
	pGetClientRect     = user32.NewProc("GetClientRect")
	pSendMessageW      = user32.NewProc("SendMessageW")
	pSetWindowTextW    = user32.NewProc("SetWindowTextW")
	pGetWindowTextW    = user32.NewProc("GetWindowTextW")
	pGetWindowTextLenW = user32.NewProc("GetWindowTextLengthW")
	pSetFocus          = user32.NewProc("SetFocus")
	pEnableWindow      = user32.NewProc("EnableWindow")
	pCreateMenu        = user32.NewProc("CreateMenu")
	pCreatePopupMenu   = user32.NewProc("CreatePopupMenu")
	pAppendMenuW       = user32.NewProc("AppendMenuW")
	pSetMenu           = user32.NewProc("SetMenu")
	pMessageBoxW       = user32.NewProc("MessageBoxW")
	pDestroyWindow     = user32.NewProc("DestroyWindow")
	pGetKeyState       = user32.NewProc("GetKeyState")
	pLoadCursorW       = user32.NewProc("LoadCursorW")
	pLoadImageW        = user32.NewProc("LoadImageW")
	pGetDpiForWindow   = user32.NewProc("GetDpiForWindow")
	pSetProcessDpiCtx  = user32.NewProc("SetProcessDpiAwarenessContext")
	pCreateFontW       = gdi32.NewProc("CreateFontW")
	pGetStockObject    = gdi32.NewProc("GetStockObject")
	pGetModuleHandleW  = kernel32.NewProc("GetModuleHandleW")
)

const (
	wsOverlappedWindow = 0x00CF0000
	wsChild            = 0x40000000
	wsVisible          = 0x10000000
	wsClipChildren     = 0x02000000
	wsTabStop          = 0x00010000
	wsBorder           = 0x00800000
	esAutoHScroll      = 0x0080
	bsPushButton       = 0x00000000
	ssCenterImage      = 0x0200
	cwUseDefault       = 0x80000000
	swShow             = 5
	wmDestroy          = 0x0002
	wmSize             = 0x0005
	wmSetFont          = 0x0030
	wmSetIcon          = 0x0080
	wmKeyDown          = 0x0100
	wmChar             = 0x0102
	wmCommand          = 0x0111
	wmClose            = 0x0010
	wmMove             = 0x0003
	emSetSel           = 0x00B1
	mfString           = 0x0000
	mfPopup            = 0x0010
	mfSeparator        = 0x0800
	vkReturn           = 0x0D
	vkEscape           = 0x1B
	vkF5               = 0x74
	vkLeft             = 0x25
	vkRight            = 0x27
	vkBack             = 0x08
	vkDelete           = 0x2E
	vkControl          = 0x11
	vkMenu             = 0x12
	vkShift            = 0x10
	gwlpWndProc        = ^uintptr(3) // -4
	imageIcon          = 1
	lrLoadFromFile     = 0x0010
	lrDefaultSize      = 0x0040
	mbOK               = 0x0000
	mbIconInfo         = 0x0040
)

// menu / button command ids
const (
	idBack = 100 + iota
	idForward
	idReload
	idAddress
	idNewWindow
	idOpenLocation
	idClose
	idQuit
	idHome
	idWipe
	idZoomIn
	idZoomOut
	idZoomReset
	idShortcuts
	idPrivacy
	idAbout
)

type wndClassEx struct {
	size, style                        uint32
	wndProc                            uintptr
	clsExtra, wndExtra                 int32
	instance, icon, cursor, background uintptr
	menuName, className                *uint16
	iconSm                             uintptr
}

type msgT struct {
	hwnd    uintptr
	message uint32
	wParam  uintptr
	lParam  uintptr
	time    uint32
	pt      struct{ x, y int32 }
}

type rect struct{ left, top, right, bottom int32 }

type app struct {
	hwnd, webHost, address, back, forward, reload, badge uintptr
	account                                              uintptr // the localplace account button
	editProc                                             uintptr
	font                                                 uintptr
	web                                                  *edge.Chromium
	dataDir                                              string
	zoom                                                 float64
}

var theApp *app

func u16(s string) *uint16 { p, _ := windows.UTF16PtrFromString(s); return p }

func (a *app) scale(px int) int32 {
	dpi, _, _ := pGetDpiForWindow.Call(a.hwnd)
	if dpi == 0 {
		dpi = 96
	}
	return int32(px * int(dpi) / 96)
}

func run(start, rules string) error {
	_ = rules // Windows blocks by host list (see blocked); WebKit rules are mac-only
	if pSetProcessDpiCtx.Find() == nil {
		pSetProcessDpiCtx.Call(^uintptr(3)) // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 (-4)
	}

	dir, err := os.MkdirTemp("", "privvy-")
	if err != nil {
		return err
	}
	a := &app{dataDir: dir, zoom: 1}
	theApp = a
	defer a.wipeDisk()

	inst, _, _ := pGetModuleHandleW.Call(0)
	cursor, _, _ := pLoadCursorW.Call(0, 32512) // IDC_ARROW
	icon := a.loadIcon()
	cls := wndClassEx{
		wndProc:    syscall.NewCallback(wndProc),
		instance:   inst,
		icon:       icon,
		iconSm:     icon,
		cursor:     cursor,
		background: 16, // COLOR_BTNFACE + 1
		className:  u16("PrivvyWindow"),
	}
	cls.size = uint32(unsafe.Sizeof(cls))
	if r, _, e := pRegisterClassExW.Call(uintptr(unsafe.Pointer(&cls))); r == 0 {
		return e
	}
	host := wndClassEx{
		wndProc:   syscall.NewCallback(hostProc),
		instance:  inst,
		cursor:    cursor,
		className: u16("PrivvyWebHost"),
	}
	host.size = uint32(unsafe.Sizeof(host))
	pRegisterClassExW.Call(uintptr(unsafe.Pointer(&host)))

	a.hwnd, _, _ = pCreateWindowExW.Call(0, uintptr(unsafe.Pointer(u16("PrivvyWindow"))),
		uintptr(unsafe.Pointer(u16("privvy"))), wsOverlappedWindow|wsClipChildren,
		cwUseDefault, cwUseDefault, 1280, 860, 0, 0, inst, 0)
	if a.hwnd == 0 {
		return errors.New("could not create window")
	}
	pSendMessageW.Call(a.hwnd, wmSetIcon, 1, icon)
	pSendMessageW.Call(a.hwnd, wmSetIcon, 0, icon)

	a.font, _, _ = pCreateFontW.Call(uintptr(-a.scale(15)), 0, 0, 0, 400, 0, 0, 0, 1, 0, 0, 5, 0,
		uintptr(unsafe.Pointer(u16("Segoe UI"))))
	a.back = a.child("BUTTON", "←", wsTabStop|bsPushButton, idBack)
	a.forward = a.child("BUTTON", "→", wsTabStop|bsPushButton, idForward)
	a.reload = a.child("BUTTON", "↻", wsTabStop|bsPushButton, idReload)
	a.address = a.childEx(0x200 /*WS_EX_CLIENTEDGE*/, "EDIT", "", wsTabStop|esAutoHScroll|wsBorder, idAddress)
	badge := "private"
	if proxyURL != "" {
		badge = "private · via home"
	}
	a.badge = a.child("STATIC", badge, ssCenterImage, 0)
	a.account = a.child("BUTTON", "Sign in", wsTabStop|bsPushButton, idAccount)
	a.refreshAccount()
	a.webHost, _, _ = pCreateWindowExW.Call(0, uintptr(unsafe.Pointer(u16("PrivvyWebHost"))), 0,
		wsChild|wsVisible|wsClipChildren, 0, 0, 10, 10, a.hwnd, 0, inst, 0)
	a.editProc, _, _ = pSetWindowLongPtrW.Call(a.address, gwlpWndProc, syscall.NewCallback(editProc))
	a.buildMenu()

	pShowWindow.Call(a.hwnd, swShow)
	pUpdateWindow.Call(a.hwnd)
	a.layout()

	if proxyURL != "" {
		// WebView2 reads extra browser arguments from this variable when it
		// starts. Chromium resolves host names at a SOCKS5 proxy, so DNS goes
		// through the proxy too.
		os.Setenv("WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS", "--proxy-server="+proxyURL)
	}
	a.web = edge.NewChromium()
	a.web.DataPath = dir
	a.web.SetGlobalPermission(edge.CoreWebView2PermissionStateDeny) // no camera/mic/location prompts by default
	a.web.NavigationCompletedCallback = func(*edge.ICoreWebView2, *edge.ICoreWebView2NavigationCompletedEventArgs) { a.sync() }
	a.web.AcceleratorKeyCallback = a.accelerator
	a.web.WebResourceRequestedCallback = a.filter
	if !a.web.Embed(a.webHost) {
		return errors.New("Microsoft Edge WebView2 runtime not found; install it from https://go.microsoft.com/fwlink/p/?LinkId=2124703")
	}
	a.web.Resize()
	if wv := a.web.WebView(); wv != nil {
		_ = wv.AddWebResourceRequestedFilter("*", edge.COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL)
	}
	if s, err := a.web.GetSettings(); err == nil {
		_ = s.PutAreDevToolsEnabled(false)
		_ = s.PutIsStatusBarEnabled(true)
	}
	a.web.Navigate(start)

	var m msgT
	for {
		r, _, _ := pGetMessageW.Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0)
		if int32(r) <= 0 {
			break
		}
		// Shortcuts also work while the address bar or a button has focus.
		if (m.message == wmKeyDown || m.message == 0x0104) && a.accelerator(uint(m.wParam)) {
			continue
		}
		pTranslateMessage.Call(uintptr(unsafe.Pointer(&m)))
		pDispatchMessageW.Call(uintptr(unsafe.Pointer(&m)))
	}
	return nil
}

func (a *app) child(class, text string, style uintptr, id int) uintptr {
	return a.childEx(0, class, text, style, id)
}

func (a *app) childEx(ex uintptr, class, text string, style uintptr, id int) uintptr {
	h, _, _ := pCreateWindowExW.Call(ex, uintptr(unsafe.Pointer(u16(class))), uintptr(unsafe.Pointer(u16(text))),
		wsChild|wsVisible|style, 0, 0, 10, 10, a.hwnd, uintptr(id), 0, 0)
	pSendMessageW.Call(h, wmSetFont, a.font, 1)
	return h
}

func (a *app) loadIcon() uintptr {
	f := filepath.Join(os.TempDir(), "privvy-icon.ico")
	if err := os.WriteFile(f, appIconICO, 0o600); err != nil {
		return 0
	}
	h, _, _ := pLoadImageW.Call(0, uintptr(unsafe.Pointer(u16(f))), imageIcon, 0, 0, lrLoadFromFile|lrDefaultSize)
	return h
}

func (a *app) layout() {
	var r rect
	pGetClientRect.Call(a.hwnd, uintptr(unsafe.Pointer(&r)))
	bar, pad, btn, badge, acct := a.scale(40), a.scale(6), a.scale(34), a.scale(64), a.scale(110)
	h := bar - 2*pad
	x := pad
	for _, b := range []uintptr{a.back, a.forward, a.reload} {
		pMoveWindow.Call(b, uintptr(x), uintptr(pad), uintptr(btn), uintptr(h), 1)
		x += btn + a.scale(2)
	}
	x += pad
	addrW := r.right - x - badge - acct - 3*pad
	pMoveWindow.Call(a.address, uintptr(x), uintptr(pad), uintptr(addrW), uintptr(h), 1)
	pMoveWindow.Call(a.badge, uintptr(r.right-acct-badge-2*pad), uintptr(pad), uintptr(badge), uintptr(h), 1)
	pMoveWindow.Call(a.account, uintptr(r.right-acct-pad), uintptr(pad), uintptr(acct), uintptr(h), 1)
	pMoveWindow.Call(a.webHost, 0, uintptr(bar), uintptr(r.right), uintptr(r.bottom-bar), 1)
	if a.web != nil {
		a.web.Resize()
	}
}

func (a *app) buildMenu() {
	bar, _, _ := pCreateMenu.Call()
	add := func(m uintptr, id int, label string) {
		pAppendMenuW.Call(m, mfString, uintptr(id), uintptr(unsafe.Pointer(u16(label))))
	}
	sep := func(m uintptr) { pAppendMenuW.Call(m, mfSeparator, 0, 0) }
	sub := func(label string, fill func(m uintptr)) {
		m, _, _ := pCreatePopupMenu.Call()
		fill(m)
		pAppendMenuW.Call(bar, mfPopup, m, uintptr(unsafe.Pointer(u16(label))))
	}
	sub("&File", func(m uintptr) {
		add(m, idNewWindow, "&New Window\tCtrl+N")
		add(m, idOpenLocation, "&Open Location…\tCtrl+L")
		sep(m)
		add(m, idClose, "&Close and Wipe\tCtrl+W")
	})
	sub("&Edit", func(m uintptr) {
		add(m, idOpenLocation, "&Search or Enter Address\tCtrl+K")
	})
	sub("&View", func(m uintptr) {
		add(m, idReload, "&Reload\tF5")
		sep(m)
		add(m, idZoomIn, "Zoom &In\tCtrl++")
		add(m, idZoomOut, "Zoom &Out\tCtrl+-")
		add(m, idZoomReset, "&Actual Size\tCtrl+0")
	})
	sub("&Go", func(m uintptr) {
		add(m, idBack, "&Back\tAlt+Left")
		add(m, idForward, "&Forward\tAlt+Right")
		add(m, idHome, "&Home (DuckDuckGo)\tAlt+Home")
	})
	sub("&Privacy", func(m uintptr) {
		add(m, idWipe, "&Wipe Now\tCtrl+Shift+Delete")
		sep(m)
		add(m, idPrivacy, "&How privvy Keeps You Private")
	})
	sub("&Help", func(m uintptr) {
		add(m, idShortcuts, "&Keyboard Shortcuts\tCtrl+/")
		add(m, idAbout, "&About privvy")
	})
	pSetMenu.Call(a.hwnd, bar)
}

func (a *app) command(id int) {
	wv := a.webview()
	switch id {
	case idBack:
		if wv != nil {
			_ = wv.GoBack()
		}
	case idForward:
		if wv != nil {
			_ = wv.GoForward()
		}
	case idReload:
		if wv != nil {
			_ = wv.Reload()
		}
	case idHome:
		a.web.Navigate("https://duckduckgo.com/")
	case idOpenLocation:
		pSetFocus.Call(a.address)
		pSendMessageW.Call(a.address, emSetSel, 0, ^uintptr(0))
	case idNewWindow:
		// Each window is its own process with its own throwaway profile.
		if exe, err := os.Executable(); err == nil {
			_ = exec.Command(exe, relaunchArgs()...).Start()
		}
	case idClose, idQuit:
		pDestroyWindow.Call(a.hwnd)
	case idWipe:
		a.wipeNow()
	case idZoomIn, idZoomOut, idZoomReset:
		switch id {
		case idZoomIn:
			a.zoom = minf(a.zoom*1.1, 3)
		case idZoomOut:
			a.zoom = maxf(a.zoom/1.1, 0.5)
		default:
			a.zoom = 1
		}
		// COM's ZoomFactor takes a double, which can't go through syscall on amd64;
		// keyboard zoom is native (Ctrl +/-), the menu zooms through the page.
		a.web.Eval(fmt.Sprintf("document.documentElement.style.zoom=%.2f", a.zoom))
	case idShortcuts:
		a.info("Keyboard shortcuts",
			"Ctrl+L / Ctrl+K\tAddress bar / search\n"+
				"Ctrl+N\t\tNew window\n"+
				"Ctrl+W\t\tClose and wipe\n"+
				"Alt+Left / Alt+Right\tBack / Forward\n"+
				"F5 / Ctrl+R\tReload\n"+
				"Alt+Home\t\tHome (DuckDuckGo)\n"+
				"Ctrl++ / Ctrl+- / Ctrl+0\tZoom\n"+
				"Ctrl+Shift+Delete\tWipe Now")
	case idPrivacy:
		a.info("How privvy keeps you private",
			"• Each window uses a throwaway profile in a temp folder, deleted when you close it.\n"+
				"• Wipe Now (Ctrl+Shift+Delete) starts over with a fresh, empty profile.\n"+
				"• About 90 ad, analytics and fingerprinting networks are blocked.\n"+
				"• Search goes to DuckDuckGo.\n"+
				"• No telemetry, no update pings. The account button only reads your localplace sign-in on this computer.")
	case idAccount:
		a.accountClick()
	case idAbout:
		a.info("privvy "+version, "A private browser you open from the terminal.\n\nNothing is kept after you close it. Trackers are blocked. No telemetry.")
	}
}

func (a *app) webview() *edge.ICoreWebView2 {
	if a.web == nil {
		return nil
	}
	return a.web.WebView()
}

func (a *app) info(title, text string) {
	pMessageBoxW.Call(a.hwnd, uintptr(unsafe.Pointer(u16(text))), uintptr(unsafe.Pointer(u16(title))), mbOK|mbIconInfo)
}

// wipeNow restarts with a brand-new empty profile, then deletes the old one.
func (a *app) wipeNow() {
	cur := ""
	if wv := a.webview(); wv != nil {
		cur, _ = wv.GetSource()
	}
	if exe, err := os.Executable(); err == nil {
		args := relaunchArgs()
		if strings.HasPrefix(cur, "http") {
			args = append(args, cur)
		}
		_ = exec.Command(exe, args...).Start()
	}
	pDestroyWindow.Call(a.hwnd)
}

func (a *app) wipeDisk() {
	// The Edge helper processes release the profile a moment after the window closes.
	for i := 0; i < 20; i++ {
		if err := os.RemoveAll(a.dataDir); err == nil {
			return
		}
		time.Sleep(250 * time.Millisecond)
	}
}

func (a *app) sync() {
	wv := a.webview()
	if wv == nil {
		return
	}
	if src, err := wv.GetSource(); err == nil {
		pSetWindowTextW.Call(a.address, uintptr(unsafe.Pointer(u16(src))))
	}
	title, _ := wv.GetDocumentTitle()
	if title == "" {
		title = "privvy"
	} else {
		title += " — privvy"
	}
	pSetWindowTextW.Call(a.hwnd, uintptr(unsafe.Pointer(u16(title))))
	pEnableWindow.Call(a.back, boolPtr(wv.GetCanGoBack()))
	pEnableWindow.Call(a.forward, boolPtr(wv.GetCanGoForward()))
}

func (a *app) go_(typed string) {
	if u := normalize(typed); u != "" {
		a.web.Navigate(u)
		a.web.Focus()
	}
}

func (a *app) addressText() string {
	n, _, _ := pGetWindowTextLenW.Call(a.address)
	buf := make([]uint16, n+1)
	pGetWindowTextW.Call(a.address, uintptr(unsafe.Pointer(&buf[0])), n+1)
	return windows.UTF16ToString(buf)
}

func keyDown(vk uintptr) bool {
	r, _, _ := pGetKeyState.Call(vk)
	return int16(r) < 0
}

// accelerator handles shortcuts while the page has focus. Returns true if handled.
func (a *app) accelerator(vk uint) bool {
	ctrl, alt, shift := keyDown(vkControl), keyDown(vkMenu), keyDown(vkShift)
	switch {
	case ctrl && (vk == 'L' || vk == 'K'):
		a.command(idOpenLocation)
	case ctrl && vk == 'N':
		a.command(idNewWindow)
	case ctrl && vk == 'W':
		a.command(idClose)
	case ctrl && shift && vk == vkDelete:
		a.command(idWipe)
	case ctrl && vk == 'R', vk == vkF5:
		a.command(idReload)
	case alt && vk == vkLeft:
		a.command(idBack)
	case alt && vk == vkRight:
		a.command(idForward)
	case alt && vk == 0x24: // Home
		a.command(idHome)
	case ctrl && vk == 0xBF: // /
		a.command(idShortcuts)
	default:
		return false
	}
	return true
}

// filter answers tracker requests with an empty 403 so they never leave the machine.
func (a *app) filter(req *edge.ICoreWebView2WebResourceRequest, args *edge.ICoreWebView2WebResourceRequestedEventArgs) {
	raw, err := req.GetUri()
	if err != nil {
		return
	}
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" {
		return
	}
	page := ""
	if wv := a.webview(); wv != nil {
		if src, err := wv.GetSource(); err == nil {
			if pu, err := url.Parse(src); err == nil {
				page = pu.Hostname()
			}
		}
	}
	if !blocked(u.Hostname(), u.Path, page) {
		return
	}
	env := a.web.Environment()
	if env == nil {
		return
	}
	if resp, err := env.CreateWebResourceResponse(nil, 403, "Blocked by privvy", ""); err == nil {
		_ = args.PutResponse(resp)
	}
}

func wndProc(hwnd, msg, wp, lp uintptr) uintptr {
	a := theApp
	switch msg {
	case wmSize:
		if a != nil && a.address != 0 {
			a.layout()
		}
		return 0
	case wmMove:
		if a != nil && a.web != nil {
			_ = a.web.NotifyParentWindowPositionChanged()
		}
	case wmCommand:
		if a != nil {
			id := int(wp & 0xFFFF)
			if id != idAddress {
				a.command(id)
				return 0
			}
		}
	case wmActivate: // back from signing in (or out) in localplace: show it
		if a != nil && wp&0xFFFF != 0 {
			a.refreshAccount()
		}
	case wmDestroy:
		pPostQuitMessage.Call(0)
		return 0
	}
	r, _, _ := pDefWindowProcW.Call(hwnd, msg, wp, lp)
	return r
}

func hostProc(hwnd, msg, wp, lp uintptr) uintptr {
	if msg == wmSize && theApp != nil && theApp.web != nil {
		theApp.web.Resize()
	}
	r, _, _ := pDefWindowProcW.Call(hwnd, msg, wp, lp)
	return r
}

// editProc: Enter in the address bar navigates; Escape returns to the page.
func editProc(hwnd, msg, wp, lp uintptr) uintptr {
	a := theApp
	switch {
	case msg == wmKeyDown && wp == vkReturn:
		a.go_(a.addressText())
		return 0
	case msg == wmChar && (wp == '\r' || wp == 0x1B):
		return 0 // swallow the beep
	case msg == wmKeyDown && wp == vkEscape:
		a.sync()
		a.web.Focus()
		return 0
	case msg == wmKeyDown && keyDown(vkControl) && wp == 'A':
		pSendMessageW.Call(hwnd, emSetSel, 0, ^uintptr(0))
		return 0
	}
	r, _, _ := pCallWindowProcW.Call(a.editProc, hwnd, msg, wp, lp)
	return r
}

func boolPtr(b bool) uintptr {
	if b {
		return 1
	}
	return 0
}

func minf(a, b float64) float64 {
	if a < b {
		return a
	}
	return b
}

func maxf(a, b float64) float64 {
	if a > b {
		return a
	}
	return b
}

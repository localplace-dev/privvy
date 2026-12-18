//go:build windows

package main

// Tabs on Windows: one window, a page (its own WebView2 in its own host
// window) per tab, all in this window's throwaway profile. A row of tab
// buttons sits above the toolbar. A tab that shows a localplace lane gets the
// lane sidebar on the right (Messages and Details), as on macOS.

import (
	"net/url"
	"strconv"
	"strings"
	"unsafe"

	"privvy.dev/internal/webview2/edge"
)

type tab struct {
	host, btn, close uintptr
	id               int // its buttons' ids: id (select) and id+1 (close)
	web              *edge.Chromium
	title            string
	panel            string // the lane sidebar, if this tab shows a localplace lane
	panelPort        int
}

const (
	bsPushLike    = 0x1000
	bsRadioButton = 0x0004
	bmSetCheck    = 0x00F1
	swHide        = 0
	wmAppPanel    = 0x8000 + 7 // WM_APP+7: a lane sidebar lookup finished
	tabIDBase     = 5000
	idNewTab      = 300 + 20 + iota
	idCloseTab
	idCloseWindow
	idNextTab
	idPrevTab
	idSidebar
)

var pPostMessageW = user32.NewProc("PostMessageW")

type panelResult struct {
	t    *tab
	port int
	url  string
}

func (a *app) tabByID(id int) (*tab, bool) {
	for _, t := range a.tabs {
		if id == t.id {
			return t, false
		}
		if id == t.id+1 {
			return t, true
		}
	}
	return nil, false
}

func (a *app) tabByHost(h uintptr) *tab {
	for _, t := range a.tabs {
		if t.host == h {
			return t
		}
	}
	return nil
}

// newTab opens a page in a new tab: next to the current one when selected,
// last otherwise.
func (a *app) newTab(start string, sel bool) (*tab, error) {
	a.nextID += 2
	t := &tab{id: tabIDBase + a.nextID, title: "New tab"}
	t.host, _, _ = pCreateWindowExW.Call(0, uintptr(unsafe.Pointer(u16("PrivvyWebHost"))), 0,
		wsChild|wsClipChildren, 0, 0, 10, 10, a.hwnd, 0, a.inst, 0)
	t.btn = a.child("BUTTON", t.title, wsTabStop|bsPushLike|bsRadioButton, t.id)
	t.close = a.child("BUTTON", "×", bsPushButton, t.id+1)

	t.web = edge.NewChromium()
	t.web.DataPath = a.dataDir
	t.web.SetGlobalPermission(edge.CoreWebView2PermissionStateDeny) // no camera/mic/location prompts by default
	t.web.NavigationCompletedCallback = func(*edge.ICoreWebView2, *edge.ICoreWebView2NavigationCompletedEventArgs) { a.tabNavigated(t) }
	t.web.AcceleratorKeyCallback = a.accelerator
	t.web.WebResourceRequestedCallback = func(req *edge.ICoreWebView2WebResourceRequest, args *edge.ICoreWebView2WebResourceRequestedEventArgs) {
		a.filter(t, req, args)
	}

	at := len(a.tabs)
	if sel && a.cur != nil {
		for i, o := range a.tabs {
			if o == a.cur {
				at = i + 1
			}
		}
	}
	a.tabs = append(a.tabs, nil)
	copy(a.tabs[at+1:], a.tabs[at:])
	a.tabs[at] = t
	a.layout()

	pShowWindow.Call(t.host, swShow) // WebView2 starts in a visible host
	if !t.web.Embed(t.host) {
		return nil, errWebView2
	}
	if wv := t.web.WebView(); wv != nil {
		_ = wv.AddWebResourceRequestedFilter("*", edge.COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL)
	}
	if s, err := t.web.GetSettings(); err == nil {
		_ = s.PutAreDevToolsEnabled(false)
		_ = s.PutIsStatusBarEnabled(true)
	}
	t.web.Resize()
	if sel || a.cur == nil {
		a.selectTab(t)
	} else {
		pShowWindow.Call(t.host, swHide)
	}
	if start != "" {
		t.web.Navigate(start)
	}
	return t, nil
}

func (a *app) selectTab(t *tab) {
	a.cur = t
	a.web, a.webHost = t.web, t.host
	for _, o := range a.tabs {
		if o == t {
			pShowWindow.Call(o.host, swShow)
			pSendMessageW.Call(o.btn, bmSetCheck, 1, 0)
		} else {
			pShowWindow.Call(o.host, swHide)
			pSendMessageW.Call(o.btn, bmSetCheck, 0, 0)
		}
	}
	a.layout()
	a.sync()
	a.syncSidebar()
	t.web.Focus()
}

func (a *app) closeTab(t *tab) {
	if len(a.tabs) <= 1 {
		pDestroyWindow.Call(a.hwnd)
		return
	}
	i := 0
	for j, o := range a.tabs {
		if o == t {
			i = j
		}
	}
	a.tabs = append(a.tabs[:i], a.tabs[i+1:]...)
	if c := t.web.GetController(); c != nil {
		_ = c.Close() // ends the page's browser processes
	}
	for _, h := range []uintptr{t.host, t.btn, t.close} {
		pDestroyWindow.Call(h)
	}
	if t == a.cur {
		if i >= len(a.tabs) {
			i = len(a.tabs) - 1
		}
		a.selectTab(a.tabs[i])
	} else {
		a.layout()
	}
}

func (a *app) stepTab(d int) {
	if len(a.tabs) < 2 {
		return
	}
	for i, o := range a.tabs {
		if o == a.cur {
			a.selectTab(a.tabs[(i+d+len(a.tabs))%len(a.tabs)])
			return
		}
	}
}

// selectTabNumber: Ctrl+1 to 8 pick a tab, Ctrl+9 the last (as in other browsers).
func (a *app) selectTabNumber(n int) {
	i := n - 1
	if n == 9 {
		i = len(a.tabs) - 1
	}
	if i >= 0 && i < len(a.tabs) {
		a.selectTab(a.tabs[i])
	}
}

// tabNavigated: a tab finished loading a page.
func (a *app) tabNavigated(t *tab) {
	if wv := t.web.WebView(); wv != nil {
		title, _ := wv.GetDocumentTitle()
		src, _ := wv.GetSource()
		if title == "" {
			if u, err := url.Parse(src); err == nil && u.Host != "" {
				title = u.Host
			}
		}
		if title != "" {
			t.title = title
			label := title
			if r := []rune(label); len(r) > 28 {
				label = string(r[:27]) + "…"
			}
			pSetWindowTextW.Call(t.btn, uintptr(unsafe.Pointer(u16(label))))
		}
		a.findPanel(t, src)
	}
	if t == a.cur {
		a.sync()
	}
}

// findPanel asks localplace (off the UI thread) whether a localhost page is
// one of its lanes; the answer comes back as wmAppPanel.
func (a *app) findPanel(t *tab, src string) {
	port := 0
	if u, err := url.Parse(src); err == nil {
		if h := strings.ToLower(u.Hostname()); h == "localhost" || h == "127.0.0.1" {
			port, _ = strconv.Atoi(u.Port())
		}
	}
	if port == t.panelPort {
		return
	}
	t.panelPort = port
	if port == 0 {
		t.panel = ""
		if t == a.cur {
			a.syncSidebar()
		}
		return
	}
	go func() {
		a.panels <- panelResult{t, port, panelURL(port)}
		pPostMessageW.Call(a.hwnd, wmAppPanel, 0, 0)
	}()
}

func (a *app) panelsArrived() {
	for {
		select {
		case r := <-a.panels:
			if r.t.panelPort != r.port {
				continue
			}
			r.t.panel = r.url
			if r.t == a.cur {
				a.syncSidebar()
			}
		default:
			return
		}
	}
}

// syncSidebar shows the current tab's lane sidebar (if it has one and the
// person hasn't hidden it), creating the sidebar's web view the first time.
func (a *app) syncSidebar() {
	p := ""
	if a.cur != nil {
		p = a.cur.panel
	}
	show := p != "" && a.sideWanted
	if p == "" {
		pShowWindow.Call(a.sideBtn, swHide)
	} else {
		pShowWindow.Call(a.sideBtn, swShow)
	}
	a.sideOpen = show
	a.layout()
	if !show {
		pShowWindow.Call(a.sideHost, swHide)
		return
	}
	pShowWindow.Call(a.sideHost, swShow)
	if a.side == nil {
		a.side = edge.NewChromium()
		a.side.DataPath = a.dataDir
		a.side.AcceleratorKeyCallback = a.accelerator
		if !a.side.Embed(a.sideHost) {
			a.side = nil
			return
		}
		if s, err := a.side.GetSettings(); err == nil {
			_ = s.PutAreDevToolsEnabled(false)
			_ = s.PutIsStatusBarEnabled(false)
		}
	}
	a.side.Resize()
	if a.sideURL != p {
		a.sideURL = p
		a.side.Navigate(p)
	}
}

func (a *app) toggleSidebar() {
	if a.cur == nil || a.cur.panel == "" {
		return
	}
	a.sideWanted = !a.sideWanted
	a.syncSidebar()
}

// layoutTabs places the tab row: each tab as wide as fits, up to 200px.
func (a *app) layoutTabs(width, top, h int32) {
	pad, plus, closeW := a.scale(6), a.scale(30), a.scale(24)
	n := int32(len(a.tabs))
	if n == 0 {
		return
	}
	w := (width - 2*pad - plus - a.scale(4)) / n
	if max := a.scale(200); w > max {
		w = max
	}
	x := pad
	for _, t := range a.tabs {
		pMoveWindow.Call(t.btn, uintptr(x), uintptr(top), uintptr(w-closeW), uintptr(h), 1)
		pMoveWindow.Call(t.close, uintptr(x+w-closeW), uintptr(top), uintptr(closeW-a.scale(2)), uintptr(h), 1)
		x += w
	}
	pMoveWindow.Call(a.plus, uintptr(x+a.scale(2)), uintptr(top), uintptr(plus), uintptr(h), 1)
}

Vendored from github.com/jchv/go-webview2 (MIT, see LICENSE), commit 56598839c808.
Changed for privvy: added navigation calls (GoBack, GoForward, Reload, Stop, GetSource,
GetDocumentTitle, GetCanGoBack, GetCanGoForward) on ICoreWebView2, Close on the controller, and a WebView()
accessor on Chromium. Everything else is unchanged.

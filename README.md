<p align="center"><img src="assets/app-icon-1024.png" width="96" alt="privvy"></p>

# privvy, by localplace

**The private browser for testing and everyday browsing.** Every window starts clean and keeps nothing,
trackers are blocked, and it opens from your terminal or your AI agent. Part of the
[localplace](https://localplace.dev) ecosystem: `localplace 3000 -privvy` opens your app on your phone
and in a clean privvy window at once.

```
privvy                 open DuckDuckGo
privvy example.com     open a site
privvy best tacos      search
```

- **Nothing remembered.** Cookies, logins, cache and history are thrown away when you quit. On macOS they never touch the disk at all; on Windows they live in a throwaway temp profile that's deleted on close.
- **Trackers blocked.** About 90 of the biggest ad, analytics and fingerprinting networks (Google Analytics, DoubleClick, Meta Pixel, Hotjar, data brokers and more) are blocked when other sites try to load them.
- **Wipe Now.** One key (Cmd/Ctrl-Shift-Delete) signs you out of everything without closing your windows.
- **No account, no telemetry, no update pings.** Search goes to DuckDuckGo.
- **Real pages.** privvy uses the web engine your OS already has (Safari's WebKit on macOS, Edge's WebView2 on Windows), so sites look and work exactly right and the app stays tiny.

## Install

One line, no security pop-ups, and you get the `privvy` command:

```
# Mac
curl -fsSL https://localplace.dev/privvy/install.sh | sh

# Windows (PowerShell)
irm https://localplace.dev/privvy/install-windows.txt | iex
```

Or download the file for your computer from the Releases page:

| Computer | File |
|---|---|
| Mac (Apple Silicon and Intel) | `privvy-macos.zip` (the app) |
| Windows 10/11 | `privvy-windows-amd64.exe` (or `-arm64`) |

Windows uses the Microsoft Edge WebView2 runtime, which comes with Windows 10 and 11.

**About the security warning on downloads:** privvy isn't signed with a paid Apple or Microsoft certificate yet, so a downloaded file shows "Apple could not verify…" or "Windows protected your PC". The install commands above avoid it. Otherwise: on a Mac, try to open it once, then System Settings → Privacy & Security → Open Anyway; on Windows, More info → Run anyway.

## Keys

| | macOS | Windows |
|---|---|---|
| Address bar / search | Cmd-L or Cmd-K | Ctrl+L or Ctrl+K |
| New window | Cmd-N | Ctrl+N |
| Back / Forward | Cmd-[ / Cmd-] | Alt+Left / Alt+Right |
| Reload | Cmd-R | F5 or Ctrl+R |
| Home (DuckDuckGo) | Cmd-Shift-H | Alt+Home |
| Zoom | Cmd + / - / 0 | Ctrl + / - / 0 |
| Wipe Now | Cmd-Shift-Delete | Ctrl+Shift+Delete |
| Quit and wipe | Cmd-Q | Ctrl+W |

Every shortcut is also in the menu bar.

## Build

```
./build.sh test            # tests (Mac and Windows code)
./build.sh run example.com # build and open on this Mac
./build.sh dist v0.1.0     # release files into dist/
```

macOS builds need a Mac with the Xcode command line tools. Windows builds cross-compile from anywhere.

## License

MIT. The Windows engine bindings in `internal/webview2` are adapted from [go-webview2](https://github.com/jchv/go-webview2) (MIT).

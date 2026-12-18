// privvy: a private web browser you launch from the terminal.
//
//	privvy                 opens DuckDuckGo
//	privvy example.com     opens a site
//	privvy best tacos      searches
//
// Every window keeps cookies, cache and history in memory only; they are gone
// when privvy quits. Trackers and ad networks are blocked. No telemetry.
package main

import (
	"fmt"
	"net"
	"net/url"
	"os"
	"runtime"
	"strings"
)

var version = "dev"

// proxyURL, when set (--proxy socks5://127.0.0.1:PORT), sends every page
// load through that proxy: localplace Pro uses it to browse through your
// home machine over Circuit. Empty means a normal direct connection.
var proxyURL string

// takeProxy pulls --proxy URL (or --proxy=URL) out of args.
func takeProxy(args []string) ([]string, error) {
	var rest []string
	for i := 0; i < len(args); i++ {
		a := args[i]
		switch {
		case a == "--proxy" && i+1 < len(args):
			proxyURL = args[i+1]
			i++
		case strings.HasPrefix(a, "--proxy="):
			proxyURL = strings.TrimPrefix(a, "--proxy=")
		default:
			rest = append(rest, a)
		}
	}
	if proxyURL == "" {
		return rest, nil
	}
	u, err := url.Parse(proxyURL)
	if err != nil || u.Scheme != "socks5" || u.Port() == "" || u.Hostname() == "" {
		return nil, fmt.Errorf("--proxy must look like socks5://127.0.0.1:1080, got %q", proxyURL)
	}
	if ip := net.ParseIP(u.Hostname()); ip == nil || !ip.IsLoopback() {
		return nil, fmt.Errorf("--proxy must be on this computer (127.0.0.1)")
	}
	return rest, nil
}

// relaunchArgs are the arguments a new privvy process needs to behave like
// this one (Windows opens new windows and wipes by relaunching).
func relaunchArgs() []string {
	if proxyURL == "" {
		return nil
	}
	return []string{"--proxy", proxyURL}
}

func init() {
	// The native window toolkit must run on the process's main thread.
	runtime.LockOSThread()
}

func main() {
	args := os.Args[1:]
	if len(args) > 0 {
		switch args[0] {
		case "-h", "--help", "help":
			fmt.Println(usage)
			return
		case "-v", "-version", "--version", "version":
			fmt.Println("privvy " + version)
			return
		}
	}
	args = takeControl(args)
	args, err := takeProxy(args)
	if err != nil {
		fmt.Fprintln(os.Stderr, "privvy:", err)
		os.Exit(2)
	}
	if len(args) == 2 && args[0] == "--workspace" {
		// Only localplace's own workspace server, on this computer.
		u, err := url.Parse(args[1])
		if err != nil || u.Scheme != "http" || u.Hostname() != "127.0.0.1" || u.Query().Get("t") == "" {
			fmt.Fprintln(os.Stderr, "privvy: --workspace takes the URL localplace gives it (localplace mcp: workspace_open)")
			os.Exit(2)
		}
		if err := workspace(args[1]); err != nil {
			fmt.Fprintln(os.Stderr, "privvy:", err)
			os.Exit(1)
		}
		return
	}
	snap, args, isSnap, err := takeSnapshotFlags(args)
	if err != nil {
		fmt.Fprintln(os.Stderr, "privvy:", err)
		os.Exit(2)
	}
	start := normalize(strings.Join(args, " "))
	if len(args) > 1 && args[0] == "--tabs" {
		// privvy --tabs a.com b.com: one window, a tab each (localplace opens lanes this way).
		var urls []string
		for _, a := range args[1:] {
			if u := normalize(a); u != "" {
				urls = append(urls, u)
			}
		}
		start = strings.Join(urls, "\n")
	}
	if start == "" {
		start = "https://duckduckgo.com/"
	}
	if isSnap {
		runSnapshot(snap, start)
		return
	}
	if controlFile != "" {
		if err := startControl(); err != nil {
			fmt.Fprintln(os.Stderr, "privvy:", err)
			os.Exit(1)
		}
		controlOn()
	}
	if err := run(start, blockRulesJSON()); err != nil {
		fmt.Fprintln(os.Stderr, "privvy:", err)
		os.Exit(1)
	}
}

const usage = `privvy - private browser you open from the terminal

  privvy                 open DuckDuckGo
  privvy example.com     open a site
  privvy best tacos      search DuckDuckGo
  privvy --tabs a.com b.com   one window, a tab for each

Nothing is saved: cookies, cache and history live in memory and are wiped
when you quit. Trackers and ad networks are blocked. No account, no telemetry.

  privvy --snapshot shot.png [--size 390x844] [--full-page] [--mobile] site
                         load the page in a hidden clean window and save a
                         screenshot plus shot.json: console errors, failed
                         requests, layout problems (macOS; used by localplace)

  privvy --control FILE [site]
                         let an AI agent use this window through localplace
                         (macOS; localplace's browser tools start it this way)

  privvy --proxy socks5://127.0.0.1:PORT [site]
                         browse through a local proxy (localplace Pro's
                         Circuit uses this to browse through your home machine)

Every shortcut is in the menu bar (Help > Keyboard Shortcuts).
Wipe Now: Cmd/Ctrl-Shift-Delete. Quit wipes everything.`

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
	"os"
	"runtime"
	"strings"
)

var version = "dev"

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
		case "-v", "--version", "version":
			fmt.Println("privvy " + version)
			return
		}
	}
	start := normalize(strings.Join(args, " "))
	if start == "" {
		start = "https://duckduckgo.com/"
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

Nothing is saved: cookies, cache and history live in memory and are wiped
when you quit. Trackers and ad networks are blocked. No account, no telemetry.

Every shortcut is in the menu bar (Help > Keyboard Shortcuts).
Wipe Now: Cmd/Ctrl-Shift-Delete. Quit wipes everything.`

package main

// privvy --control FILE: localplace drives this privvy for an AI agent, the
// way Claude uses Chrome: tabs, go to a page, click, type, read it, see what
// went wrong, take a screenshot. A small server on 127.0.0.1 takes the
// commands; its port and a random token go in FILE (0600), which only the
// person's own localplace reads. The window says an agent can use it, and
// marks the tabs it used.

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// controlFile is where --control writes the server's address ("" = off).
var controlFile string

// takeControl pulls --control FILE (or --control=FILE) out of args.
func takeControl(args []string) []string {
	var rest []string
	for i := 0; i < len(args); i++ {
		switch a := args[i]; {
		case a == "--control" && i+1 < len(args):
			controlFile = args[i+1]
			i++
		case strings.HasPrefix(a, "--control="):
			controlFile = strings.TrimPrefix(a, "--control=")
		default:
			rest = append(rest, a)
		}
	}
	return rest
}

var (
	ctlMu      sync.Mutex
	ctlWaiting = map[int64]chan string{}
	ctlNext    atomic.Int64
)

// controlDone is the window's answer to command id.
func controlDone(id int64, result string) {
	ctlMu.Lock()
	ch := ctlWaiting[id]
	delete(ctlWaiting, id)
	ctlMu.Unlock()
	if ch != nil {
		ch <- result
	}
}

// startControl serves commands for the window and writes controlFile.
func startControl() error {
	if !controlSupported {
		return errors.New("--control isn't on this system yet (macOS is)")
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return err
	}
	b := make([]byte, 24)
	rand.Read(b)
	token := hex.EncodeToString(b)
	srv := &http.Server{ReadHeaderTimeout: 5 * time.Second, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.URL.Path != "/do" ||
			subtle.ConstantTimeCompare([]byte(r.Header.Get("X-Privvy-Token")), []byte(token)) != 1 {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, 1<<20))
		if err != nil || !json.Valid(body) {
			http.Error(w, "bad command", http.StatusBadRequest)
			return
		}
		id := ctlNext.Add(1)
		ch := make(chan string, 1)
		ctlMu.Lock()
		ctlWaiting[id] = ch
		ctlMu.Unlock()
		controlSend(id, string(body))
		w.Header().Set("Content-Type", "application/json")
		select {
		case res := <-ch:
			io.WriteString(w, res)
		case <-time.After(60 * time.Second):
			ctlMu.Lock()
			delete(ctlWaiting, id)
			ctlMu.Unlock()
			io.WriteString(w, `{"error":"privvy didn't answer in 60 seconds"}`)
		}
	})}
	go srv.Serve(ln)
	info, _ := json.Marshal(map[string]any{"port": ln.Addr().(*net.TCPAddr).Port, "token": token, "pid": os.Getpid()})
	tmp := controlFile + ".tmp"
	if err := os.WriteFile(tmp, info, 0o600); err != nil {
		return fmt.Errorf("--control: %w", err)
	}
	return os.Rename(tmp, controlFile)
}

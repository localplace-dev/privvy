package main

// The lane sidebar: when a tab shows a localplace lane (a page on this
// computer's localhost), localplace has a sidebar for it with the branch's
// talk and its data. privvy asks the localplace it ships with; nothing leaves
// this computer.

import (
	"context"
	"net/url"
	"os/exec"
	"strconv"
	"strings"
	"time"
)

// panelURL is localplace's sidebar for the lane on port, or "".
func panelURL(port int) string {
	lp := localplacePath()
	if lp == "" || port <= 0 || port > 65535 {
		return ""
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, lp, "panel-url", strconv.Itoa(port))
	hideWindow(cmd)
	out, err := cmd.Output()
	if err != nil {
		return ""
	}
	s := strings.TrimSpace(string(out))
	// Only localplace's own server on this computer.
	if u, err := url.Parse(s); err != nil || u.Scheme != "http" || u.Hostname() != "127.0.0.1" || !strings.HasPrefix(u.Path, "/ws/panel/") {
		return ""
	}
	return s
}

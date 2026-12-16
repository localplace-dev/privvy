package main

import (
	"net"
	"net/url"
	"strings"
)

const searchURL = "https://duckduckgo.com/?q="

// normalize turns whatever the user typed into a URL to load:
// a full URL, a bare domain, localhost, an IP, or else a DuckDuckGo search.
func normalize(input string) string {
	s := strings.TrimSpace(input)
	if s == "" {
		return ""
	}
	lower := strings.ToLower(s)
	for _, p := range []string{"http://", "https://", "file://", "about:"} {
		if strings.HasPrefix(lower, p) {
			return s
		}
	}
	if strings.ContainsAny(s, " \t") {
		return searchURL + url.QueryEscape(s)
	}
	host := s
	if i := strings.IndexAny(host, "/?#"); i >= 0 {
		host = host[:i]
	}
	hostOnly := host
	if h, _, err := net.SplitHostPort(host); err == nil {
		hostOnly = h
	}
	switch {
	case hostOnly == "localhost" || strings.HasSuffix(hostOnly, ".localhost") || strings.HasSuffix(hostOnly, ".local"):
		return "http://" + s
	case net.ParseIP(hostOnly) != nil:
		return "http://" + s
	case strings.Contains(hostOnly, ".") && !strings.HasPrefix(hostOnly, ".") && !strings.HasSuffix(hostOnly, "."):
		return "https://" + s
	}
	return searchURL + url.QueryEscape(s)
}

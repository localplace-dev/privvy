package main

import (
	"strings"
	"testing"
)

func TestNormalize(t *testing.T) {
	cases := map[string]string{
		"":                      "",
		"example.com":           "https://example.com",
		"news.ycombinator.com/": "https://news.ycombinator.com/",
		"https://x.com/a":       "https://x.com/a",
		"localhost:3000":        "http://localhost:3000",
		"192.168.1.20:8080/x":   "http://192.168.1.20:8080/x",
		"printer.local":         "http://printer.local",
		"best tacos boston":     "https://duckduckgo.com/?q=best+tacos+boston",
		"golang":                "https://duckduckgo.com/?q=golang",
		"about:blank":           "about:blank",
	}
	for in, want := range cases {
		if got := normalize(in); got != want {
			t.Errorf("normalize(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestRulesJSONIsValid(t *testing.T) {
	js := blockRulesJSON()
	if len(js) < 100 || js[0] != '[' {
		t.Fatalf("rules look wrong: %.80s", js)
	}
}

func TestBlocked(t *testing.T) {
	cases := []struct {
		host, path, page string
		want             bool
	}{
		{"www.google-analytics.com", "/g/collect", "news.example.com", true},
		{"stats.g.doubleclick.net", "/x", "example.com", true},
		{"connect.facebook.net", "/en_US/fbevents.js", "shop.example.com", true},
		{"connect.facebook.net", "/sdk.js", "connect.facebook.net", false}, // first-party
		{"example.com", "/app.js", "example.com", false},
		{"notdoubleclick.net", "/", "example.com", false},
		{"www.redditstatic.com", "/ads/pixel.js", "example.com", true},
		{"www.redditstatic.com", "/shreddit/app.js", "example.com", false},
	}
	for _, c := range cases {
		if got := blocked(c.host, c.path, c.page); got != c.want {
			t.Errorf("blocked(%q,%q,%q) = %v, want %v", c.host, c.path, c.page, got, c.want)
		}
	}
}

func TestTakeProxy(t *testing.T) {
	for _, c := range []struct {
		in   []string
		ok   bool
		rest string
	}{
		{[]string{"--proxy", "socks5://127.0.0.1:1080", "example.com"}, true, "example.com"},
		{[]string{"--proxy=socks5://127.0.0.1:9", "best", "tacos"}, true, "best tacos"},
		{[]string{"--proxy", "http://127.0.0.1:1080"}, false, ""},
		{[]string{"--proxy", "socks5://10.0.0.5:1080"}, false, ""},
		{[]string{"example.com"}, true, "example.com"},
	} {
		proxyURL = ""
		rest, err := takeProxy(c.in)
		if (err == nil) != c.ok || (c.ok && strings.Join(rest, " ") != c.rest) {
			t.Errorf("%v: rest=%v err=%v", c.in, rest, err)
		}
	}
	proxyURL = ""
}

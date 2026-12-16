package main

import (
	"encoding/json"
	"regexp"
	"strings"
)

// trackers are blocked whenever a page from another site loads them
// (third-party only, so visiting e.g. facebook.com itself still works).
// Kept short on purpose: the biggest ad, analytics and fingerprinting networks.
var trackers = []string{
	// ads
	"doubleclick.net", "googlesyndication.com", "googleadservices.com", "adservice.google.com",
	"amazon-adsystem.com", "adnxs.com", "criteo.com", "criteo.net", "taboola.com", "outbrain.com",
	"rubiconproject.com", "pubmatic.com", "openx.net", "casalemedia.com", "smartadserver.com",
	"adsrvr.org", "moatads.com", "media.net", "bidswitch.net", "sharethrough.com", "teads.tv",
	"3lift.com", "indexww.com", "yieldmo.com", "adform.net", "contextweb.com", "spotxchange.com",
	"zemanta.com", "mgid.com", "revcontent.com", "advertising.com", "adroll.com", "quantserve.com",
	// analytics and session recording
	"google-analytics.com", "googletagmanager.com", "googletagservices.com", "analytics.google.com",
	"hotjar.com", "hotjar.io", "fullstory.com", "mouseflow.com", "crazyegg.com", "luckyorange.com",
	"mixpanel.com", "segment.io", "segment.com", "amplitude.com", "heap.io", "heapanalytics.com",
	"newrelic.com", "nr-data.net", "chartbeat.com", "chartbeat.net", "scorecardresearch.com",
	"comscore.com", "parsely.com", "clarity.ms", "statcounter.com", "kissmetrics.com",
	// social trackers and pixels
	"connect.facebook.net", "facebook.net", "pixel.facebook.com", "analytics.twitter.com",
	"ads-twitter.com", "static.ads-twitter.com", "px.ads.linkedin.com", "snap.licdn.com",
	"ct.pinterest.com", "analytics.tiktok.com", "bat.bing.com", "sc-static.net", "tr.snapchat.com",
	"redditstatic.com/ads", "alb.reddit.com",
	// data brokers and fingerprinting
	"bluekai.com", "demdex.net", "krxd.net", "exelator.com", "agkn.com", "rlcdn.com",
	"tapad.com", "liadm.com", "crwdcntrl.net", "everesttech.net", "omtrdc.net", "2o7.net",
	"fingerprintjs.com", "fpjs.io", "permutive.com", "id5-sync.com", "zeotap.com",
}

type rule struct {
	Trigger map[string]any `json:"trigger"`
	Action  map[string]any `json:"action"`
}

// blockRulesJSON is a WebKit content-blocker rule list.
func blockRulesJSON() string {
	rules := make([]rule, 0, len(trackers))
	for _, d := range trackers {
		host, path := d, ""
		for i, c := range d {
			if c == '/' {
				host, path = d[:i], d[i:]
				break
			}
		}
		// WebKit's rule regex has no alternation; request URLs always carry a path.
		filter := `^[a-z]+://([^/:]+\.)?` + regexp.QuoteMeta(host) + `[:/]`
		if path != "" {
			filter = `^[a-z]+://([^/:]+\.)?` + regexp.QuoteMeta(host) + `(:[0-9]+)?` + regexp.QuoteMeta(path)
		}
		rules = append(rules, rule{
			Trigger: map[string]any{"url-filter": filter, "load-type": []string{"third-party"}},
			Action:  map[string]any{"type": "block"},
		})
	}
	b, _ := json.Marshal(rules)
	return string(b)
}

// blocked reports whether a request to host+path should be dropped while
// visiting page (a hostname, may be empty). Same list as the WebKit rules,
// third-party only: a site's own requests to itself are never blocked.
func blocked(host, path, page string) bool {
	host = strings.ToLower(strings.TrimSuffix(host, "."))
	page = strings.ToLower(page)
	for _, d := range trackers {
		dh, dp := d, ""
		if i := strings.IndexByte(d, '/'); i >= 0 {
			dh, dp = d[:i], d[i:]
		}
		if host != dh && !strings.HasSuffix(host, "."+dh) {
			continue
		}
		if dp != "" && !strings.HasPrefix(path, dp) {
			continue
		}
		if page != "" && (page == dh || strings.HasSuffix(page, "."+dh)) {
			return false // first-party
		}
		return true
	}
	return false
}

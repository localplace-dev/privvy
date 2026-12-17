package main

import (
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
)

// snapshotOptions are the --snapshot flags.
type snapshotOptions struct {
	png, report   string
	width, height int
	fullPage      bool
	wait, timeout int // milliseconds
	mobile        bool
	steps         string // --steps FILE: JSON list of actions to run before the shot
}

// takeSnapshotFlags pulls --snapshot and its options out of args. ok is
// false when --snapshot isn't there.
func takeSnapshotFlags(args []string) (o snapshotOptions, rest []string, ok bool, err error) {
	o = snapshotOptions{width: 1280, height: 800, wait: 800, timeout: 20000}
	for i := 0; i < len(args); i++ {
		a := args[i]
		val := func() string {
			if i+1 < len(args) {
				i++
				return args[i]
			}
			err = fmt.Errorf("%s needs a value", a)
			return ""
		}
		switch a {
		case "--snapshot":
			o.png, ok = val(), true
		case "--report":
			o.report = val()
		case "--size":
			w, h, found := strings.Cut(val(), "x")
			o.width, _ = strconv.Atoi(w)
			o.height, _ = strconv.Atoi(h)
			if !found || o.width < 200 || o.height < 200 || o.width > 3840 || o.height > 3840 {
				err = errors.New("--size must be WIDTHxHEIGHT between 200 and 3840, e.g. 390x844")
			}
		case "--full-page":
			o.fullPage = true
		case "--mobile":
			o.mobile = true
		case "--wait":
			o.wait, _ = strconv.Atoi(val())
		case "--steps":
			b, rerr := os.ReadFile(val())
			if rerr != nil {
				err = fmt.Errorf("--steps: %v", rerr)
			}
			o.steps = string(b)
			o.timeout = 60000 // steps take longer than a load
		default:
			rest = append(rest, a)
		}
	}
	if ok && o.report == "" {
		o.report = strings.TrimSuffix(o.png, ".png") + ".json"
	}
	if o.wait < 0 || o.wait > 15000 {
		o.wait = 800
	}
	return o, rest, ok, err
}

func runSnapshot(o snapshotOptions, url string) {
	if err := snapshot(o, url, blockRulesJSON()); err != nil {
		fmt.Fprintln(os.Stderr, "privvy:", err)
		os.Exit(1)
	}
}

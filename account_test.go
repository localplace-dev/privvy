package main

import (
	"encoding/base64"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestAccountLabel(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("LOCALPLACE_HOME", dir)
	t.Setenv("PATH", dir) // a "localplace" on PATH
	os.WriteFile(filepath.Join(dir, "localplace"), []byte("#!/bin/sh\n"), 0o755)
	now := time.Now()
	if l, _, launch := accountLabel(now); l != "Sign in" || launch == "" {
		t.Fatalf("no license: %q %q", l, launch)
	}
	key := func(json string) string {
		return "PP1." + base64.RawURLEncoding.EncodeToString([]byte(json)) + ".sig"
	}
	os.WriteFile(filepath.Join(dir, "license.key"), []byte(key(`{"e":"a@b.co","p":"team","x":`+itoa(now.Add(time.Hour).Unix())+`}`)), 0o600)
	if l, tip, _ := accountLabel(now); l != "Company" || tip == "" {
		t.Fatalf("company: %q", l)
	}
	os.WriteFile(filepath.Join(dir, "license.key"), []byte(key(`{"e":"a@b.co","p":"pro","x":1}`)), 0o600)
	if l, _, _ := accountLabel(now); l != "Sign in" {
		t.Fatalf("ended license should show Sign in: %q", l)
	}
}

func itoa(n int64) string { return fmtInt(n) }

func fmtInt(n int64) string {
	if n == 0 {
		return "0"
	}
	s := ""
	for n > 0 {
		s = string(rune('0'+n%10)) + s
		n /= 10
	}
	return s
}

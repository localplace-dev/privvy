package main

// The look, shared with localplace: "space" (default), "classic" or
// "classic-dark", kept in localplace's settings folder so the localplace app,
// its sidebar and privvy all change together. A preference, not browsing data.

import (
	"os"
	"path/filepath"
	"strings"
)

func lookPath() string {
	dir := os.Getenv("LOCALPLACE_HOME")
	if dir == "" {
		base, _ := os.UserConfigDir()
		dir = filepath.Join(base, "localplace")
	}
	return filepath.Join(dir, "theme")
}

func currentLook() string {
	b, _ := os.ReadFile(lookPath())
	switch t := strings.TrimSpace(string(b)); t {
	case "classic", "classic-dark":
		return t
	}
	return "space"
}

func saveLook(t string) {
	if t != "classic" && t != "classic-dark" {
		t = "space"
	}
	os.MkdirAll(filepath.Dir(lookPath()), 0o700)
	os.WriteFile(lookPath(), []byte(t+"\n"), 0o600)
}

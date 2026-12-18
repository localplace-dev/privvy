package main

// The localplace account, as privvy shows it: one account for localplace and
// privvy. privvy only reads what localplace saved (to show "Pro" or "Sign
// in"); signing in happens in localplace, which the button opens. Nothing is
// sent anywhere from here.

import (
	"encoding/base64"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

const accountGrace = 14 * 24 * time.Hour

// localplacePath finds the localplace app: the one privvy ships inside, then
// the usual places.
func localplacePath() string {
	if p := os.Getenv("PRIVVY_LOCALPLACE"); p != "" { // a specific localplace, e.g. a dev build
		return p
	}
	if self, err := os.Executable(); err == nil {
		// .../localplace.app/Contents/Resources/privvy.app/Contents/MacOS/privvy
		if i := strings.Index(self, "/Contents/Resources/privvy.app/"); i > 0 {
			p := self[:i] + "/Contents/MacOS/localplace"
			if _, err := os.Stat(p); err == nil {
				return p
			}
		}
	}
	home, _ := os.UserHomeDir()
	var cands []string
	switch runtime.GOOS {
	case "darwin":
		cands = []string{"/Applications/localplace.app/Contents/MacOS/localplace", filepath.Join(home, "Applications/localplace.app/Contents/MacOS/localplace")}
	case "windows":
		// The localplace installer puts privvy.exe next to localplace.exe.
		if self, err := os.Executable(); err == nil {
			cands = append(cands, filepath.Join(filepath.Dir(self), "localplace.exe"))
		}
		if d := os.Getenv("LOCALAPPDATA"); d != "" {
			cands = append(cands, filepath.Join(d, "Programs", "localplace", "localplace.exe"))
		}
	}
	for _, c := range cands {
		if _, err := os.Stat(c); err == nil {
			return c
		}
	}
	if p, err := exec.LookPath("localplace"); err == nil {
		return p
	}
	return ""
}

// accountInfo is the account as the button's menu needs it.
func accountInfo(now time.Time) (signedIn bool, plan, email, launch string) {
	label, tip, launch := accountLabel(now)
	switch label {
	case "Pro", "Company":
		email = strings.TrimSuffix(strings.TrimPrefix(tip, "Signed in to localplace as "), ". Click to open localplace.")
		return true, label, email, launch
	}
	return false, "", "", launch
}

// accountLabel says what the account button shows, its tooltip, and the
// localplace to open ("" means send them to localplace.dev to get it).
func accountLabel(now time.Time) (label, tip, launch string) {
	launch = localplacePath()
	if launch == "" {
		return "Get localplace", "One account for localplace and privvy. Get localplace to sign in.", ""
	}
	dir := os.Getenv("LOCALPLACE_HOME")
	if dir == "" {
		base, _ := os.UserConfigDir()
		dir = filepath.Join(base, "localplace")
	}
	b, err := os.ReadFile(filepath.Join(dir, "license.key"))
	if err == nil {
		parts := strings.Split(strings.Join(strings.Fields(string(b)), ""), ".")
		if len(parts) == 3 {
			if raw, err := base64.RawURLEncoding.DecodeString(parts[1]); err == nil {
				var l struct {
					Email string `json:"e"`
					Plan  string `json:"p"`
					Exp   int64  `json:"x"`
				}
				if json.Unmarshal(raw, &l) == nil && (l.Plan == "solo" || now.Before(time.Unix(l.Exp, 0).Add(accountGrace))) {
					name := "Pro"
					if l.Plan == "team" {
						name = "Company"
					}
					return name, "Signed in to localplace as " + l.Email + ". Click to open localplace.", launch
				}
			}
		}
	}
	return "Sign in", "One account for localplace and privvy. Click to sign in in localplace (free until you do).", launch
}

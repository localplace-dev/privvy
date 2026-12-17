//go:build !darwin

package main

import "errors"

func snapshot(o snapshotOptions, url, rules string) error {
	return errors.New("--snapshot works on macOS so far (Windows is coming)")
}

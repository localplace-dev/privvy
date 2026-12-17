//go:build !darwin

package main

import "errors"

func snapshot(o snapshotOptions, url, rules string) error {
	return errors.New("--snapshot works on macOS so far (Windows is coming)")
}

func workspace(stateURL string) error {
	return errors.New("the workspace works on macOS so far (Windows is coming)")
}

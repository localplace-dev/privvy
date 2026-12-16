//go:build !darwin && !windows

package main

import "errors"

func run(start, rules string) error {
	return errors.New("this platform isn't supported yet (macOS and Windows are)")
}

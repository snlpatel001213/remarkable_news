//go:build !rmpp
// +build !rmpp

package main

import (
	"os"
	"strings"
)

func GetScreenSize() (int, int) {
	// Auto-detect reMarkable Paper Pro (device tree model "reMarkable Ferrari")
	// even if compiled without the "rmpp" build tag.
	for _, path := range []string{"/proc/device-tree/model", "/sys/devices/soc0/machine"} {
		if data, err := os.ReadFile(path); err == nil {
			model := strings.ToLower(strings.TrimRight(string(data), "\x00\r\n "))
			if strings.Contains(model, "ferrari") {
				return 1620, 2160
			}
		}
	}
	return 1404, 1872
}

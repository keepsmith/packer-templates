// SPDX-License-Identifier: MPL-2.0

package ami

import (
	"slices"
	"strconv"
	"strings"
)

// ShouldMarkReleaseLatest reports whether tag is a stable OpenBao release
// newer than every published stable OpenBao release.
func ShouldMarkReleaseLatest(tag string, published []string) bool {
	candidate, ok := stableOpenBaoReleaseOrder(tag)
	if !ok {
		return false
	}

	for _, tag := range published {
		current, ok := stableOpenBaoReleaseOrder(tag)
		if ok && slices.Compare(candidate[:], current[:]) <= 0 {
			return false
		}
	}

	return true
}

func stableOpenBaoReleaseOrder(tag string) ([4]uint64, bool) {
	var order [4]uint64
	match := openBaoTagPattern.FindStringSubmatch(tag)
	if match == nil {
		return order, false
	}

	parts := strings.Split(match[1], ".")
	if len(parts) != 3 {
		return order, false
	}

	for i, part := range append(parts, match[2]) {
		value, err := strconv.ParseUint(part, 10, 64)
		if err != nil {
			return order, false
		}
		order[i] = value
	}

	return order, true
}

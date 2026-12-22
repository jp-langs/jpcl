// float.go
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package number

import (
	"strconv"
	"strings"
)

// Float retains a fractional marker for finite whole-valued floats.
func Float(value float64) string {
	text := strconv.FormatFloat(value, 'g', -1, 64)
	if !strings.ContainsAny(text, ".eE") {
		return text + ".0"
	}
	return text
}

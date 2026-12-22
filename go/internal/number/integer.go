// integer.go
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package number

import "math/big"

// Zig bundles the Go terminal tools alongside its signed 128-bit parser.
// Set by the linker only for those binaries.
var Target string

var minI128 = new(big.Int).Lsh(big.NewInt(-1), 127)

func Supported(integer *big.Int) bool {
	return Target != "zig" || integer.BitLen() < 128 || integer.Cmp(minI128) == 0
}

// yaml.go
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package cli

import (
	"fmt"
	"math/big"
	"strings"

	"go.yaml.in/yaml/v3"
)

// The YAML resolver falls back to float or string for integers outside its
// native range. Mark those scalars before decoding so no digits are lost.
func decodeYAML(document *yaml.Node, data *map[string]any) error {
	large := map[*yaml.Node]*big.Int{}
	var mark func(*yaml.Node)
	mark = func(node *yaml.Node) {
		for _, child := range node.Content {
			mark(child)
		}
		if node.Kind != yaml.ScalarNode || node.Style != 0 && node.Tag != "!!int" {
			return
		}
		text := strings.ReplaceAll(node.Value, "_", "")
		integer, ok := new(big.Int).SetString(text, 0)
		if !ok {
			integer, ok = new(big.Int).SetString(text, 10)
		}
		if ok && !integer.IsInt64() {
			large[node] = integer
			node.Tag = "!!str"
		}
	}
	mark(document)
	// Keep the decoder's duplicate key, alias expansion and cycle checks.
	if err := document.Decode(data); err != nil || len(large) == 0 {
		return err
	}
	return restoreIntegers(document.Content[0], *data, large)
}

func restoreIntegers(node *yaml.Node, value any, large map[*yaml.Node]*big.Int) error {
	for index, child := range node.Content {
		if node.Kind == yaml.MappingNode && index%2 == 0 {
			if child.ShortTag() == "!!merge" {
				return fmt.Errorf("YAML merge with oversized integers is unsupported")
			}
			continue
		}
		if child.Kind == yaml.AliasNode {
			child = child.Alias
		}
		integer := large[child]
		var nested any
		switch container := value.(type) {
		case map[string]any:
			key := node.Content[index-1]
			if key.Kind != yaml.ScalarNode {
				return fmt.Errorf("expected a scalar YAML key")
			}
			nested = container[key.Value]
			if integer != nil {
				container[key.Value] = integer
			}
		case []any:
			nested = container[index]
			if integer != nil {
				container[index] = integer
			}
		default:
			return fmt.Errorf("expected a YAML sequence or string-keyed mapping")
		}
		if err := restoreIntegers(child, nested, large); err != nil {
			return err
		}
	}
	return nil
}

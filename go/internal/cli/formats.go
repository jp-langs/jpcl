// formats.go
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package cli

import (
	"bytes"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"math"
	"math/big"
	"os"
	"strings"
	"unicode/utf8"

	jpcl "github.com/jpcl-lang/jpcl/go/v2"
	"github.com/jpcl-lang/jpcl/go/v2/internal/number"
	"github.com/pelletier/go-toml/v2"
	"go.yaml.in/yaml/v3"
	"gopkg.in/ini.v1"
)

func init() {
	for _, format := range []string{"yaml", "toml", "ini"} {
		for _, direction := range []string{"from-", "to-"} {
			name := direction + format
			registry = append(registry, command{name, "convert " + direction[:len(direction)-1] + " " + strings.ToUpper(format), func(args []string, stdout, stderr io.Writer, stdin io.Reader) int {
				flags := flag.NewFlagSet(name, flag.ContinueOnError)
				flags.SetOutput(io.Discard)
				output := flags.String("o", "", "destination")
				flags.StringVar(output, "output", "", "destination")
				flags.Usage = func() { fmt.Fprintf(flags.Output(), "usage: jpcli %s [-o OUTPUT] file\n", name) }
				if err := parseFlags(flags, args); err == flag.ErrHelp {
					flags.SetOutput(stdout)
					flags.Usage()
					return 0
				} else if err != nil {
					fmt.Fprintln(stderr, err)
					return 2
				}
				if flags.NArg() != 1 {
					flags.SetOutput(stderr)
					flags.Usage()
					return 2
				}
				var source []byte
				var err error
				if flags.Arg(0) == "-" {
					source, err = io.ReadAll(stdin)
				} else {
					source, err = os.ReadFile(flags.Arg(0))
				}
				var text string
				if err == nil {
					if direction == "from-" {
						text, err = importText(format, source)
					} else {
						text, err = exportText(format, source)
					}
				}
				if err != nil {
					fmt.Fprintln(stderr, err)
					return 1
				}
				return writeOutput(flags.Arg(0), *output, text, stdout, stderr)
			}})
		}
	}
}

func importText(format string, source []byte) (string, error) {
	if !utf8.Valid(source) {
		return "", fmt.Errorf("invalid UTF-8")
	}
	var data map[string]any
	var err error
	switch format {
	case "yaml":
		decoder := yaml.NewDecoder(bytes.NewReader(source))
		var document yaml.Node
		if err = decoder.Decode(&document); err == nil {
			err = decodeYAML(&document, &data)
		}
		if err == nil && decoder.Decode(new(any)) != io.EOF {
			return "", fmt.Errorf("expected one YAML document")
		}
	case "toml":
		err = toml.Unmarshal(source, &data)
	case "ini":
		var file *ini.File
		file, err = ini.LoadSources(ini.LoadOptions{
			AllowShadows:               true,
			AllowDuplicateShadowValues: true,
			PreserveEmptyShadowValues:  true,
			AllowNonUniqueSections:     true,
			IgnoreInlineComment:        true,
			PreserveSurroundedQuote:    true,
		}, source)
		if err == nil {
			data = map[string]any{}
			// Only the first section is synthetic. An explicit [DEFAULT]
			// is a named section just like any other.
			for index, section := range file.Sections() {
				target := data
				if index != 0 {
					if _, exists := data[section.Name()]; exists {
						return "", fmt.Errorf("duplicate section %q", section.Name())
					}
					target = map[string]any{}
					data[section.Name()] = target
				}
				for _, key := range section.Keys() {
					if _, exists := target[key.Name()]; exists || len(key.ValueWithShadows()) > 1 {
						return "", fmt.Errorf("duplicate INI key %q in %q", key.Name(), section.Name())
					}
					literal := json.RawMessage(key.Value())
					if json.Valid(literal) {
						target[key.Name()] = literal
					} else {
						target[key.Name()] = key.Value()
					}
				}
			}
		}
	}
	if err != nil {
		return "", err
	}
	if data == nil {
		return "", fmt.Errorf("expected a mapping")
	}
	encoded, err := json.Marshal(preserveFloats(data))
	if err != nil {
		return "", err
	}
	value, err := parseJSONOrdered(encoded)
	if err != nil {
		return "", err
	}
	return jpcl.Dumps(value.(*jpcl.Object), jpcl.DefaultStringifyOptions())
}

// encoding/json would emit whole floats as integer tokens, changing
// their type on the way through the ordered JSON decoder.
func preserveFloats(value any) any {
	switch node := value.(type) {
	case map[string]any:
		for key, child := range node {
			node[key] = preserveFloats(child)
		}
	case []any:
		for index, child := range node {
			node[index] = preserveFloats(child)
		}
	case float64:
		if !math.IsInf(node, 0) && !math.IsNaN(node) {
			return json.Number(number.Float(node))
		}
	}
	return value
}

func nativeValue(value any, format string) (any, error) {
	switch node := value.(type) {
	case *jpcl.Object:
		result := map[string]any{}
		for _, key := range node.Keys() {
			child, _ := node.Get(key)
			item, err := nativeValue(child, format)
			if err != nil {
				return nil, err
			}
			result[key] = item
		}
		return result, nil
	case []any:
		result := make([]any, len(node))
		for index, child := range node {
			item, err := nativeValue(child, format)
			if err != nil {
				return nil, err
			}
			result[index] = item
		}
		return result, nil
	case float64:
		if format == "yaml" && !math.IsInf(node, 0) && !math.IsNaN(node) {
			return &yaml.Node{
				Kind:  yaml.ScalarNode,
				Tag:   "!!float",
				Value: number.Float(node),
			}, nil
		}
	case string:
		if format == "yaml" {
			return &yaml.Node{
				Kind:  yaml.ScalarNode,
				Tag:   "!!str",
				Style: yaml.DoubleQuotedStyle,
				Value: node,
			}, nil
		}
	case *big.Int:
		if format == "toml" {
			return nil, fmt.Errorf("TOML integer outside signed 64-bit range")
		}
		if format == "yaml" {
			return &yaml.Node{
				Kind:  yaml.ScalarNode,
				Tag:   "!!int",
				Value: node.String(),
			}, nil
		}
	case nil:
		if format == "toml" {
			return nil, fmt.Errorf("%s cannot represent null", format)
		}
	}
	return value, nil
}

func exportText(format string, source []byte) (string, error) {
	obj, err := jpcl.Parse(string(source), jpcl.ParseOptions{})
	if err != nil {
		return "", err
	}
	data, err := nativeValue(obj, format)
	if err != nil {
		return "", err
	}
	var encoded []byte
	switch format {
	case "yaml":
		encoded, err = yaml.Marshal(data)
	case "toml":
		encoded, err = toml.Marshal(data)
	case "ini":
		var globals, sections strings.Builder
		for _, key := range obj.Keys() {
			if !validName(key) {
				return "", fmt.Errorf("invalid INI name %q", key)
			}
			value, _ := obj.Get(key)
			if section, ok := value.(*jpcl.Object); ok {
				fmt.Fprintf(&sections, "[%s]\n", key)
				for _, name := range section.Keys() {
					item, _ := section.Get(name)
					if err := addKey(&sections, name, item); err != nil {
						return "", err
					}
				}
			} else if err := addKey(&globals, key, value); err != nil {
				return "", err
			}
		}
		return globals.String() + sections.String(), nil
	}
	return string(encoded), err
}

func validName(name string) bool {
	return name != "" && name != "-" && strings.TrimSpace(name) == name && !strings.ContainsAny(name, "[];#=:\r\n`\"")
}

func addKey(out *strings.Builder, key string, value any) error {
	if !validName(key) {
		return fmt.Errorf("invalid INI key %q", key)
	}
	var literal bytes.Buffer
	if err := json.Compact(&literal, []byte(toJSON(value, 0, 0))); err != nil {
		return err
	}
	fmt.Fprintf(out, "%s = %s\n", key, literal.String())
	return nil
}

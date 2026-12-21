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
	"os"
	"strings"

	jpcl "github.com/jpcl-lang/jpcl/go/v2"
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
				flags.SetOutput(stderr)
				output := flags.String("o", "", "destination")
				flags.StringVar(output, "output", "", "destination")
				flags.Usage = func() { fmt.Fprintf(stderr, "usage: jpcli %s [-o OUTPUT] file\n", name) }
				if err := flags.Parse(args); err == flag.ErrHelp {
					return 0
				} else if err != nil {
					return 2
				}
				if flags.NArg() != 1 {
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
				return writeOutput(*output, text, stdout, stderr)
			}})
		}
	}
}

func importText(format string, source []byte) (string, error) {
	var data map[string]any
	var err error
	switch format {
	case "yaml":
		decoder := yaml.NewDecoder(bytes.NewReader(source))
		err = decoder.Decode(&data)
		if err == nil && decoder.Decode(new(any)) != io.EOF {
			return "", fmt.Errorf("expected one YAML document")
		}
	case "toml":
		err = toml.Unmarshal(source, &data)
	case "ini":
		var file *ini.File
		file, err = ini.LoadSources(ini.LoadOptions{
			IgnoreInlineComment:     true,
			PreserveSurroundedQuote: true,
		}, source)
		if err == nil {
			data = map[string]any{}
			for _, section := range file.Sections() {
				target := data
				if section.Name() != ini.DefaultSection {
					if _, exists := data[section.Name()]; exists {
						return "", fmt.Errorf("duplicate section %q", section.Name())
					}
					target = map[string]any{}
					data[section.Name()] = target
				}
				for _, key := range section.Keys() {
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
	encoded, err := json.Marshal(data)
	if err != nil {
		return "", err
	}
	value, err := parseJSONOrdered(encoded)
	if err != nil {
		return "", err
	}
	return jpcl.Dumps(value.(*jpcl.Object), jpcl.DefaultStringifyOptions())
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
				if key == ini.DefaultSection {
					return "", fmt.Errorf("reserved INI section %q", key)
				}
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

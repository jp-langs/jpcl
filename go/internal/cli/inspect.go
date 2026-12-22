// inspect.go
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package cli

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"sort"
	"strings"

	jpcl "github.com/jpcl-lang/jpcl/go/v2"
)

func pathParts(path string, pointer bool) ([]string, error) {
	if !pointer {
		if invalidPath(path) {
			return nil, fmt.Errorf("expected a non-empty dotted path")
		}
		return strings.Split(path, "."), nil
	}
	if !strings.HasPrefix(path, "/") {
		return nil, fmt.Errorf("pointer must begin with /")
	}
	parts := strings.Split(path[1:], "/")
	for index, part := range parts {
		if part == "" {
			return nil, fmt.Errorf("empty pointer segment")
		}
		for i := 0; i < len(part); i++ {
			if part[i] == '~' && (i+1 == len(part) || (part[i+1] != '0' && part[i+1] != '1')) {
				return nil, fmt.Errorf("invalid pointer escape")
			}
		}
		parts[index] = strings.ReplaceAll(strings.ReplaceAll(part, "~1", "/"), "~0", "~")
	}
	return parts, nil
}

func assign(root *jpcl.Object, parts []string, value any) error {
	for _, key := range parts[:len(parts)-1] {
		child, _ := root.Get(key)
		if child == nil {
			child = jpcl.NewObject()
			root.Set(key, child)
		}
		var ok bool
		root, ok = child.(*jpcl.Object)
		if !ok {
			return fmt.Errorf("cannot descend into %q", key)
		}
	}
	root.Set(parts[len(parts)-1], value)
	return nil
}

func valueType(value any) string {
	switch value.(type) {
	case nil:
		return "null"
	case string:
		return "string"
	case bool:
		return "boolean"
	case float64:
		return "float"
	case []any:
		return "array"
	case *jpcl.Object:
		return "object"
	default:
		return "integer"
	}
}

var escapeSegment = strings.NewReplacer("\\", "\\\\", ".", "\\.")
var escapeLine = strings.NewReplacer("\n", "\\n", "\r", "\\r")

func listKeys(root *jpcl.Object, recursive bool, prefix string, out *[]string) {
	keys := append([]string(nil), root.Keys()...)
	sort.Strings(keys)
	for _, key := range keys {
		name := key
		if recursive {
			name = prefix + escapeSegment.Replace(key)
		}
		*out = append(*out, name)
		if recursive {
			child, _ := root.Get(key)
			if obj, ok := child.(*jpcl.Object); ok {
				listKeys(obj, true, name+".", out)
			}
		}
	}
}

func inspect(name string) func([]string, io.Writer, io.Writer, io.Reader) int {
	return func(args []string, stdout, stderr io.Writer, stdin io.Reader) int {
		fs := flag.NewFlagSet(name, flag.ContinueOnError)
		fs.SetOutput(io.Discard)
		pointer := fs.Bool("pointer", false, "object pointer")
		var machine, recursive, raw bool
		usage := "usage: jpcli " + name + " [--pointer] file path"
		switch name {
		case "keys":
			usage = "usage: jpcli keys [--pointer] [--json] [-r|--recursive] file [path]"
			fs.BoolVar(&recursive, "recursive", false, "descend into objects")
			fs.BoolVar(&recursive, "r", false, "descend into objects")
			fs.BoolVar(&machine, "json", false, "JSON array")
		case "get":
			usage = getUsage
			fs.BoolVar(&raw, "raw", false, "raw strings")
			fs.BoolVar(&raw, "r", false, "raw strings")
		case "has":
			usage += "\nSilent path test (0 present, 1 missing)."
		}
		if err := parseFlags(fs, args); err == flag.ErrHelp {
			fmt.Fprintln(stdout, usage)
			return 0
		} else if err != nil || (fs.NArg() != 2 && !(name == "keys" && fs.NArg() == 1)) {
			fmt.Fprintln(stderr, firstLine(usage), "incorrect arguments (file required)")
			return 2
		}
		var parts []string
		var err error
		if fs.NArg() == 2 {
			parts, err = pathParts(fs.Arg(1), *pointer)
			if err != nil {
				fmt.Fprintln(stderr, err)
				return 2
			}
		}
		data, err := readInput(fs.Arg(0), stdin)
		if err != nil {
			fmt.Fprintln(stderr, err)
			return 1
		}
		var value any = data
		for _, key := range parts {
			obj, ok := value.(*jpcl.Object)
			if ok {
				value, ok = obj.Get(key)
			}
			if !ok {
				if name != "has" {
					fmt.Fprintln(stderr, "no such path:", fs.Arg(1))
				}
				return 1
			}
		}
		switch name {
		case "keys":
			obj, ok := value.(*jpcl.Object)
			if !ok {
				fmt.Fprintln(stderr, "keys requires an object")
				return 1
			}
			keys := []string{}
			listKeys(obj, recursive, "", &keys)
			if machine {
				err = json.NewEncoder(stdout).Encode(keys)
			} else {
				for _, key := range keys {
					if _, err = fmt.Fprintln(stdout, escapeLine.Replace(key)); err != nil {
						break
					}
				}
			}
		case "type":
			_, err = fmt.Fprintln(stdout, valueType(value))
		case "get":
			if text, ok := value.(string); raw && ok {
				_, err = fmt.Fprintln(stdout, text)
			} else {
				_, err = fmt.Fprintln(stdout, toJSON(value, 2, 0))
			}
		}
		if err != nil {
			fmt.Fprintln(stderr, err)
			return 1
		}
		return 0
	}
}

// main.go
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
	"strconv"
	"strings"
	"unicode/utf8"

	jpcl "github.com/jpcl-lang/jpcl/go/v2"
	"github.com/jpcl-lang/jpcl/go/v2/internal/number"
)

const checkUsage = `usage: jpcli check [-q | --json] files...

  -q, --quiet     only report errors
  --json          emit one JSON result per file`

const fmtUsage = `usage: jpcli fmt [-w] [--indent N] [--width N] [--sort-keys] files...

  -w, --write     rewrite files in place (removes comments)
  --indent N      spaces per level (default 2)
  --width N       column budget for inline arrays (default 88)
  --sort-keys     sort keys alphabetically`

const getUsage = `usage: jpcli get [--pointer] [-r] file path

  path            e.g. SERVER_ID.config.disabled_users
  -r, --raw       print strings unquoted`

const toJSONUsage = `usage: jpcli to-json [-o OUTPUT] [--indent N] file

  -o, --output    write to a file instead of stdout
  --indent N      spaces per level (default 2)`

const fromJSONUsage = `usage: jpcli from-json [-o OUTPUT] [--indent N] [--width N] [--sort-keys] file

  -o, --output    write to a file instead of stdout
  --indent N      spaces per level (default 2)
  --width N       column budget for inline arrays (default 88)
  --sort-keys     sort keys alphabetically`

type command struct {
	name string
	help string
	run  func(args []string, stdout, stderr io.Writer, stdin io.Reader) int
}

var registry = []command{
	{"check", "validate .jp files (alias: validate, --json for JSON Lines)", cmdCheck},
	{"fmt", "reformat .jp files (alias: format)", cmdFmt},
	{"get", "print one value by dotted path", inspect("get")},
	{"to-json", "convert .jp to JSON", cmdToJSON},
	{"from-json", "convert JSON to .jp", cmdFromJSON},
	{"set", "set a dotted path", cmdSet},
	{"has", "silent path test (0 present, 1 missing)", inspect("has")},
	{"keys", "list object keys", inspect("keys")},
	{"type", "print the value type", inspect("type")},
}

func run(args []string, stdout, stderr io.Writer, stdin io.Reader) int {
	if len(args) == 0 {
		fmt.Fprintf(stderr, "%s\njpcli: error: a command is required\n", firstLine(mainUsage()))
		return 2
	}
	name, rest := args[0], args[1:]
	switch name {
	case "validate":
		name = "check"
	case "format":
		name = "fmt"
	case "-h", "--help":
		fmt.Fprint(stdout, mainUsage())
		return 0
	case "--version":
		fmt.Fprintf(stdout, "jpcl %s\n", jpcl.Version)
		return 0
	}
	for _, c := range registry {
		if c.name == name {
			return c.run(rest, stdout, stderr, stdin)
		}
	}
	fmt.Fprintf(stderr, "%s\njpcli: error: invalid command '%s' (choose from %s)\n",
		firstLine(mainUsage()), name, strings.Join(commandNames(), ", "))
	return 2
}

func commandNames() []string {
	names := make([]string, len(registry))
	for i, c := range registry {
		names[i] = c.name
	}
	return names
}

func mainUsage() string {
	var b strings.Builder
	fmt.Fprintf(&b, "usage: jpcli [-h] [--version] {%s} ...\n\n", strings.Join(commandNames(), ","))
	b.WriteString("Work with .jp configuration files.\n\ncommands:\n")
	for _, c := range registry {
		fmt.Fprintf(&b, "  %-12s%s\n", c.name, c.help)
	}
	b.WriteString("\noptions:\n  -h, --help      show this help message and exit\n  --version       show the version and exit\n")
	return b.String()
}

func firstLine(s string) string {
	if i := strings.IndexByte(s, '\n'); i >= 0 {
		return s[:i]
	}
	return s
}

func readInput(path string, stdin io.Reader) (*jpcl.Object, error) {
	if path == "-" {
		data, err := io.ReadAll(stdin)
		if err != nil {
			return nil, err
		}
		return jpcl.Parse(string(data), jpcl.ParseOptions{Filename: "<stdin>"})
	}
	return jpcl.Load(path, jpcl.ParseOptions{})
}

func formatOptions(indent, width int, sortKeys bool) jpcl.StringifyOptions {
	return jpcl.StringifyOptions{Indent: indent, Width: width, SortKeys: sortKeys}
}

func writeOutput(input, output, text string, stdout, stderr io.Writer) int {
	if output == "" || output == "-" {
		if _, err := fmt.Fprint(stdout, text); err != nil {
			fmt.Fprintln(stderr, err)
			return 1
		}
		return 0
	}
	if input != "-" {
		source, readErr := os.Stat(input)
		target, statErr := os.Stat(output)
		if input == output || (readErr == nil && statErr == nil && os.SameFile(source, target)) {
			fmt.Fprintln(stderr, "output must differ from input")
			return 2
		}
	}
	if err := savePreview(output, text); err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	return 0
}

// Allow options on either side of positional arguments. The flag package
// stops at the first positional, so collect option arguments in pairs.
func parseFlags(fs *flag.FlagSet, args []string) error {
	var options, positional []string
	for len(args) > 0 {
		arg := args[0]
		args = args[1:]
		if arg == "--" {
			positional = append(positional, args...)
			break
		}
		negative := fs.Name() == "set" && len(positional) == 2 && len(arg) > 1 && arg[1] >= '0' && arg[1] <= '9'
		if !strings.HasPrefix(arg, "-") || arg == "-" || negative {
			positional = append(positional, arg)
			continue
		}
		options = append(options, arg)
		name, _, inline := strings.Cut(strings.TrimLeft(arg, "-"), "=")
		if !inline && (name == "o" || name == "output" || name == "indent" || name == "width") {
			if len(args) == 0 {
				return fmt.Errorf("missing value for %s", arg)
			}
			options = append(options, args[0])
			args = args[1:]
		}
	}
	if err := fs.Parse(append(append(options, "--"), positional...)); err != nil {
		return err
	}
	emptyOutput := false
	fs.Visit(func(option *flag.Flag) {
		if (option.Name == "o" || option.Name == "output") && option.Value.String() == "" {
			emptyOutput = true
		}
	})
	if emptyOutput {
		return fmt.Errorf("empty output path")
	}
	for _, name := range []string{"indent", "width"} {
		if option := fs.Lookup(name); option != nil && strings.HasPrefix(option.Value.String(), "-") {
			return fmt.Errorf("--%s must be nonnegative", name)
		}
	}
	return nil
}

// Commands

func cmdCheck(args []string, stdout, stderr io.Writer, stdin io.Reader) int {
	fs := flag.NewFlagSet("check", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	machine := fs.Bool("json", false, "emit JSON Lines")
	quiet := fs.Bool("q", false, "only report errors")
	fs.BoolVar(quiet, "quiet", false, "only report errors")
	help := fs.Bool("h", false, "show help")
	fs.BoolVar(help, "help", false, "show help")

	if err := parseFlags(fs, args); err != nil {
		fmt.Fprintf(stderr, "%s\njpcli check: error: %v\n", firstLine(checkUsage), err)
		return 2
	}
	if *help {
		fmt.Fprintln(stdout, checkUsage)
		return 0
	}
	files := fs.Args()
	if len(files) == 0 {
		fmt.Fprintf(stderr, "%s\njpcli check: error: the following arguments are required: files\n", firstLine(checkUsage))
		return 2
	}

	if *machine && *quiet {
		fmt.Fprintln(stderr, "--json and --quiet cannot be combined")
		return 2
	}
	failures := 0
	for _, path := range files {
		_, err := readInput(path, stdin)
		if err != nil {
			failures++
		}
		if *machine {
			result := map[string]any{
				"file":  path,
				"valid": err == nil,
			}
			if err != nil {
				result["error"] = err.Error()
			}
			if err := json.NewEncoder(stdout).Encode(result); err != nil {
				fmt.Fprintln(stderr, err)
				return 1
			}
			continue
		}
		if err != nil {
			fmt.Fprintln(stderr, err)
			continue
		}
		if !*quiet {
			fmt.Fprintf(stdout, "ok  %s\n", path)
		}
	}
	if failures > 0 {
		return 1
	}
	return 0
}

func cmdFmt(args []string, stdout, stderr io.Writer, stdin io.Reader) int {
	fs := flag.NewFlagSet("fmt", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	write := fs.Bool("w", false, "rewrite files in place (removes comments)")
	fs.BoolVar(write, "write", false, "rewrite files in place (removes comments)")
	indent := fs.Int("indent", 2, "spaces per level")
	width := fs.Int("width", 88, "column budget for inline arrays")
	sortKeys := fs.Bool("sort-keys", false, "sort keys alphabetically")
	help := fs.Bool("h", false, "show help")
	fs.BoolVar(help, "help", false, "show help")

	if err := parseFlags(fs, args); err != nil {
		fmt.Fprintf(stderr, "%s\njpcli fmt: error: %v\n", firstLine(fmtUsage), err)
		return 2
	}
	if *help {
		fmt.Fprintln(stdout, fmtUsage)
		return 0
	}
	files := fs.Args()
	if len(files) == 0 {
		fmt.Fprintf(stderr, "%s\njpcli fmt: error: the following arguments are required: files\n", firstLine(fmtUsage))
		return 2
	}

	if *write {
		for _, path := range files {
			if path == "-" {
				fmt.Fprintln(stderr, "--write requires a file")
				return 2
			}
		}
	}
	format := formatOptions(*indent, *width, *sortKeys)
	failures := 0
	for _, path := range files {
		data, err := readInput(path, stdin)
		if err != nil {
			failures++
			fmt.Fprintln(stderr, err)
			continue
		}
		text, err := jpcl.Dumps(data, format)
		if err != nil {
			failures++
			fmt.Fprintln(stderr, err)
			continue
		}
		if *write && path != "-" {
			if info, err := os.Lstat(path); err != nil || !info.Mode().IsRegular() {
				fmt.Fprintln(stderr, "refusing to replace nonregular file:", path)
				failures++
				continue
			}
			if current, err := os.ReadFile(path); err == nil && string(current) == text {
				continue
			}
			if err := jpcl.Dump(data, path, true, format); err != nil {
				failures++
				fmt.Fprintln(stderr, err)
				continue
			}
			fmt.Fprintf(stderr, "reformatted %s\n", path)
		} else {
			fmt.Fprint(stdout, text)
		}
	}
	if failures > 0 {
		return 1
	}
	return 0
}

func cmdToJSON(args []string, stdout, stderr io.Writer, stdin io.Reader) int {
	fs := flag.NewFlagSet("to-json", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	output := fs.String("o", "", "write to a file instead of stdout")
	fs.StringVar(output, "output", "", "write to a file instead of stdout")
	indent := fs.Int("indent", 2, "spaces per level")
	help := fs.Bool("h", false, "show help")
	fs.BoolVar(help, "help", false, "show help")

	if err := parseFlags(fs, args); err != nil {
		fmt.Fprintf(stderr, "%s\njpcli to-json: error: %v\n", firstLine(toJSONUsage), err)
		return 2
	}
	if *help {
		fmt.Fprintln(stdout, toJSONUsage)
		return 0
	}
	positional := fs.Args()
	if len(positional) != 1 {
		fmt.Fprintf(stderr, "%s\njpcli to-json: error: expected exactly one file argument\n", firstLine(toJSONUsage))
		return 2
	}

	data, err := readInput(positional[0], stdin)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	if *indent < 0 {
		fmt.Fprintln(stderr, "indent must be nonnegative")
		return 2
	}
	text := toJSON(data, *indent, 0) + "\n"
	return writeOutput(positional[0], *output, text, stdout, stderr)
}

func cmdFromJSON(args []string, stdout, stderr io.Writer, stdin io.Reader) int {
	fs := flag.NewFlagSet("from-json", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	output := fs.String("o", "", "write to a file instead of stdout")
	fs.StringVar(output, "output", "", "write to a file instead of stdout")
	indent := fs.Int("indent", 2, "spaces per level")
	width := fs.Int("width", 88, "column budget for inline arrays")
	sortKeys := fs.Bool("sort-keys", false, "sort keys alphabetically")
	help := fs.Bool("h", false, "show help")
	fs.BoolVar(help, "help", false, "show help")

	if err := parseFlags(fs, args); err != nil {
		fmt.Fprintf(stderr, "%s\njpcli from-json: error: %v\n", firstLine(fromJSONUsage), err)
		return 2
	}
	if *help {
		fmt.Fprintln(stdout, fromJSONUsage)
		return 0
	}
	positional := fs.Args()
	if len(positional) != 1 {
		fmt.Fprintf(stderr, "%s\njpcli from-json: error: expected exactly one file argument\n", firstLine(fromJSONUsage))
		return 2
	}

	var raw []byte
	var err error
	if positional[0] == "-" {
		raw, err = io.ReadAll(stdin)
	} else {
		raw, err = os.ReadFile(positional[0])
	}
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}

	value, err := parseJSONOrdered(raw)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	obj, ok := value.(*jpcl.Object)
	if !ok {
		fmt.Fprintln(stderr, "the top level of a .jp document must be a JSON object")
		return 1
	}
	text, err := jpcl.Dumps(obj, formatOptions(*indent, *width, *sortKeys))
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	return writeOutput(positional[0], *output, text, stdout, stderr)
}

// JSON, order-preserving in both directions

func toJSON(value any, indent, level int) string {
	switch v := value.(type) {
	case nil:
		return "null"
	case bool:
		if v {
			return "true"
		}
		return "false"
	case string:
		b, _ := json.Marshal(v)
		return string(b)
	case *big.Int:
		return v.String()
	case int64:
		return strconv.FormatInt(v, 10)
	case float64:
		switch {
		case math.IsNaN(v):
			return "NaN"
		case math.IsInf(v, 1):
			return "Infinity"
		case math.IsInf(v, -1):
			return "-Infinity"
		default:
			return number.Float(v)
		}
	case *jpcl.Object:
		return jsonObject(v, indent, level)
	case []any:
		return jsonArray(v, indent, level)
	default:
		return "null"
	}
}

func jsonObject(obj *jpcl.Object, indent, level int) string {
	keys := obj.Keys()
	if len(keys) == 0 {
		return "{}"
	}
	inner := strings.Repeat(" ", indent*(level+1))
	outer := strings.Repeat(" ", indent*level)
	parts := make([]string, len(keys))
	for i, k := range keys {
		v, _ := obj.Get(k)
		kb, _ := json.Marshal(k)
		parts[i] = fmt.Sprintf("%s: %s", kb, toJSON(v, indent, level+1))
	}
	return "{\n" + inner + strings.Join(parts, ",\n"+inner) + "\n" + outer + "}"
}

func jsonArray(values []any, indent, level int) string {
	if len(values) == 0 {
		return "[]"
	}
	inner := strings.Repeat(" ", indent*(level+1))
	outer := strings.Repeat(" ", indent*level)
	parts := make([]string, len(values))
	for i, v := range values {
		parts[i] = toJSON(v, indent, level+1)
	}
	return "[\n" + inner + strings.Join(parts, ",\n"+inner) + "\n" + outer + "]"
}

func parseJSONOrdered(data []byte) (any, error) {
	if !utf8.Valid(data) {
		return nil, fmt.Errorf("invalid UTF-8")
	}
	if !json.Valid(data) {
		return nil, fmt.Errorf("invalid JSON value")
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	tok, err := dec.Token()
	if err != nil {
		return nil, err
	}
	return decodeJSONValue(dec, tok)
}

func decodeJSONValue(dec *json.Decoder, tok json.Token) (any, error) {
	switch t := tok.(type) {
	case json.Delim:
		switch t {
		case '{':
			obj := jpcl.NewObject()
			for dec.More() {
				keyTok, err := dec.Token()
				if err != nil {
					return nil, err
				}
				key, _ := keyTok.(string)
				valTok, err := dec.Token()
				if err != nil {
					return nil, err
				}
				val, err := decodeJSONValue(dec, valTok)
				if err != nil {
					return nil, err
				}
				if _, exists := obj.Get(key); exists {
					return nil, fmt.Errorf("duplicate JSON key %q", key)
				}
				obj.Set(key, val)
			}
			if _, err := dec.Token(); err != nil { // closing '}'
				return nil, err
			}
			return obj, nil
		case '[':
			arr := []any{}
			for dec.More() {
				valTok, err := dec.Token()
				if err != nil {
					return nil, err
				}
				val, err := decodeJSONValue(dec, valTok)
				if err != nil {
					return nil, err
				}
				arr = append(arr, val)
			}
			if _, err := dec.Token(); err != nil { // closing ']'
				return nil, err
			}
			return arr, nil
		}
		return nil, fmt.Errorf("unexpected JSON delimiter %v", t)
	case json.Number:
		if i, err := t.Int64(); err == nil {
			return i, nil
		}
		if !strings.ContainsAny(t.String(), ".Ee") {
			integer, ok := new(big.Int).SetString(t.String(), 10)
			if !ok {
				return nil, fmt.Errorf("invalid JSON integer")
			}
			if !number.Supported(integer) {
				return nil, fmt.Errorf("integer outside signed 128-bit range")
			}
			return integer, nil
		}
		return t.Float64()
	default:
		return t, nil // string, bool, or nil
	}
}

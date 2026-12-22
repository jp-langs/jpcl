// edit.go
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package cli

import (
	"flag"
	"fmt"
	"io"
	"os"
	"strings"
	"unicode/utf8"

	jpcl "github.com/jpcl-lang/jpcl/go/v2"
)

func Main(name string) {
	if len(os.Args) == 2 {
		switch os.Args[1] {
		case "--version":
			fmt.Println(name, jpcl.Version)
			return
		case "--help", "-h":
			fmt.Print(strings.ReplaceAll(mainUsage(), "jpcli", name))
			return
		}
	}
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr, os.Stdin))
}

func invalidPath(path string) bool {
	return path == "" || strings.HasPrefix(path, ".") || strings.HasSuffix(path, ".") || strings.Contains(path, "..")
}

func cmdSet(args []string, stdout, stderr io.Writer, stdin io.Reader) int {
	flags := flag.NewFlagSet("set", flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	pointer := flags.Bool("pointer", false, "object pointer")
	write := flags.Bool("w", false, "replace input (drops comments)")
	flags.BoolVar(write, "write", false, "replace input (drops comments)")
	raw := flags.Bool("raw", false, "use literal string")
	flags.BoolVar(raw, "r", false, "use literal string")
	flags.Usage = func() {
		fmt.Fprintln(flags.Output(), "usage: jpcli set [-w|--write] [--raw] [--pointer] file path JSON_VALUE")
	}
	if err := parseFlags(flags, args); err == flag.ErrHelp {
		flags.SetOutput(stdout)
		flags.Usage()
		return 0
	} else if err != nil {
		fmt.Fprintln(stderr, err)
		return 2
	}
	file, path, text := flags.Arg(0), flags.Arg(1), flags.Arg(2)
	parts, pathErr := pathParts(path, *pointer)
	if flags.NArg() != 3 || pathErr != nil || len(parts) > jpcl.MaxDepth+1 || !utf8.ValidString(text) || !utf8.ValidString(path) || (*write && file == "-") {
		flags.SetOutput(stderr)
		flags.Usage()
		return 2
	}
	data, err := readInput(file, stdin)
	var value any = text
	if err == nil && !*raw {
		value, err = parseJSONOrdered([]byte(text))
	}
	if err == nil {
		err = assign(data, parts, value)
	}
	if err == nil {
		opts := formatOptions(2, 88, false)
		if *write {
			err = jpcl.Dump(data, file, true, opts)
		} else {
			var result string
			result, err = jpcl.Dumps(data, opts)
			if err == nil {
				_, err = io.WriteString(stdout, result)
			}
		}
	}
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	return 0
}

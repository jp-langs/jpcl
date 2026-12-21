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

	jpcl "github.com/jpcl-lang/jpcl/go/v2"
)

func Main(name string) {
	if name == "jpcli" && len(os.Args) == 2 && os.Args[1] == "--version" {
		fmt.Println(name, jpcl.Version)
		return
	}
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr, os.Stdin))
}

func cmdSet(args []string, stdout, stderr io.Writer, stdin io.Reader) int {
	flags := flag.NewFlagSet("set", flag.ContinueOnError)
	flags.SetOutput(stderr)
	write := flags.Bool("w", false, "replace input (drops comments)")
	flags.BoolVar(write, "write", false, "replace input (drops comments)")
	raw := flags.Bool("raw", false, "use literal string")
	flags.Usage = func() { fmt.Fprintln(stderr, "usage: jpcli set [-w|--write] [--raw] file path JSON_VALUE") }
	if err := flags.Parse(args); err == flag.ErrHelp {
		return 0
	} else if err != nil {
		return 2
	}
	file, path, text := flags.Arg(0), flags.Arg(1), flags.Arg(2)
	if flags.NArg() != 3 || strings.HasPrefix(path, ".") || strings.HasSuffix(path, ".") || strings.Contains(path, "..") || path == "" || (*write && file == "-") {
		flags.Usage()
		return 2
	}
	data, err := readInput(file, stdin)
	var value any = text
	if err == nil && !*raw {
		value, err = parseJSONOrdered([]byte(text))
	}
	if err == nil {
		cfg := jpcl.NewJPConfig(data, jpcl.ConfigOptions{})
		err = cfg.SetPath(path, value)
		data = cfg.ToDict()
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

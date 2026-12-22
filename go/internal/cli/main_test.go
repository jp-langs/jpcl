// main_test.go
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package cli

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const sample = `[SERVER_ID]
config: {
  disabled_channels:,
  disabled_users: [9892, 82082, 8209]
}

[SERVER_ID_2]
prefix: "!"
modules: {
  moderation: true,
  fun: false
}
`

func runCLI(t *testing.T, args []string, stdin string) (code int, stdout, stderr string) {
	t.Helper()
	var out, errBuf bytes.Buffer
	code = run(args, &out, &errBuf, strings.NewReader(stdin))
	return code, out.String(), errBuf.String()
}

func sampleFile(t *testing.T, contents string) string {
	t.Helper()
	if contents == "" {
		contents = sample
	}
	file := filepath.Join(t.TempDir(), "a.jp")
	if err := os.WriteFile(file, []byte(contents), 0o644); err != nil {
		t.Fatal(err)
	}
	return file
}

func TestCLICheckOK(t *testing.T) {
	code, out, _ := runCLI(t, []string{"check", sampleFile(t, "")}, "")
	if code != 0 || !strings.Contains(out, "ok") {
		t.Fatalf("code=%d out=%q", code, out)
	}
	code, out, _ = runCLI(t, []string{"check", "-q", sampleFile(t, "")}, "")
	if code != 0 || out != "" {
		t.Fatalf("quiet: code=%d out=%q", code, out)
	}
}

func TestCLICheckFailure(t *testing.T) {
	code, _, errOut := runCLI(t, []string{"check", sampleFile(t, "[s]\na 1\n")}, "")
	if code != 1 || !strings.Contains(errOut, "expected ':'") {
		t.Fatalf("code=%d err=%q", code, errOut)
	}
}

func TestCLICheckMissingFile(t *testing.T) {
	code, _, errOut := runCLI(t, []string{"check", filepath.Join(t.TempDir(), "nope.jp")}, "")
	if code != 1 || errOut == "" {
		t.Fatalf("code=%d err=%q", code, errOut)
	}
}

func TestCLICheckReadsStdin(t *testing.T) {
	code, _, _ := runCLI(t, []string{"check", "-"}, sample)
	if code != 0 {
		t.Fatalf("code=%d", code)
	}
	_, _, errOut := runCLI(t, []string{"check", "-"}, "[s]\na 1\n")
	if !strings.Contains(errOut, "<stdin>:2:4: expected ':' after key") {
		t.Fatalf("err=%q", errOut)
	}
}

func TestCLIFmtWritesInPlace(t *testing.T) {
	file := sampleFile(t, "[s]\n  a:   {b:1,}\n")
	code, _, errOut := runCLI(t, []string{"fmt", "-w", file}, "")
	if code != 0 || !strings.Contains(errOut, "reformatted") {
		t.Fatalf("code=%d err=%q", code, errOut)
	}
	got, err := os.ReadFile(file)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "[s]\na: {\n  b: 1\n}\n" {
		t.Fatalf("got %q", got)
	}
	_, _, errOut = runCLI(t, []string{"fmt", "-w", file}, "")
	if errOut != "" {
		t.Fatalf("expected no reformat on second run, got %q", errOut)
	}
}

func TestCLIFmtPrintsToStdout(t *testing.T) {
	_, out, _ := runCLI(t, []string{"fmt", "--sort-keys", "-"}, "[s]\nb: 1\na: 2\n")
	if out != "[s]\na: 2\nb: 1\n" {
		t.Fatalf("out=%q", out)
	}
}

func TestCLIGet(t *testing.T) {
	code, out, _ := runCLI(t, []string{"get", sampleFile(t, ""), "SERVER_ID.config.disabled_users"}, "")
	if code != 0 {
		t.Fatalf("code=%d", code)
	}
	var got []int
	if err := json.Unmarshal([]byte(out), &got); err != nil {
		t.Fatal(err)
	}
	want := []int{9892, 82082, 8209}
	if len(got) != len(want) || got[0] != want[0] || got[1] != want[1] || got[2] != want[2] {
		t.Fatalf("got %v", got)
	}

	_, out, _ = runCLI(t, []string{"get", "-r", sampleFile(t, ""), "SERVER_ID_2.prefix"}, "")
	if out != "!\n" {
		t.Fatalf("out=%q", out)
	}
}

func TestCLIGetMissingPath(t *testing.T) {
	code, _, errOut := runCLI(t, []string{"get", sampleFile(t, ""), "nope"}, "")
	if code != 1 || !strings.Contains(errOut, "no such path") {
		t.Fatalf("code=%d err=%q", code, errOut)
	}
}

func TestCLIJSONConversions(t *testing.T) {
	source := sampleFile(t, "")
	dir := filepath.Dir(source)
	target := filepath.Join(dir, "a.json")

	code, _, _ := runCLI(t, []string{"to-json", "-o", target, source}, "")
	if code != 0 {
		t.Fatalf("to-json code=%d", code)
	}
	back := filepath.Join(dir, "b.jp")
	code, _, _ = runCLI(t, []string{"from-json", "-o", back, target}, "")
	if code != 0 {
		t.Fatalf("from-json code=%d", code)
	}
	got, err := os.ReadFile(back)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != sample {
		t.Fatalf("got:\n%s", got)
	}
}

func TestCLIFromJSONReportsInvalidInput(t *testing.T) {
	code, _, _ := runCLI(t, []string{"from-json", "-"}, "{nope")
	if code != 1 {
		t.Fatalf("code=%d", code)
	}
	_, _, errOut := runCLI(t, []string{"from-json", "-"}, "[1, 2]")
	if !strings.Contains(errOut, "must be a JSON object") {
		t.Fatalf("err=%q", errOut)
	}
}

func TestCLIUsageErrorsExitTwo(t *testing.T) {
	if code, _, _ := runCLI(t, []string{}, ""); code != 2 {
		t.Fatalf("no command: code=%d", code)
	}
	if _, _, errOut := runCLI(t, []string{"nope"}, ""); !strings.Contains(errOut, "invalid command") {
		t.Fatalf("err=%q", errOut)
	}
	if _, _, errOut := runCLI(t, []string{"check"}, ""); !strings.Contains(errOut, "required: files") {
		t.Fatalf("err=%q", errOut)
	}
	if _, _, errOut := runCLI(t, []string{"get", "a.jp"}, ""); !strings.Contains(errOut, "required") {
		t.Fatalf("err=%q", errOut)
	}
	if code, _, _ := runCLI(t, []string{"check", "--bogus", "a.jp"}, ""); code != 2 {
		t.Fatalf("bogus flag: code=%d", code)
	}
}

func TestCLIHelpAndVersion(t *testing.T) {
	_, out, _ := runCLI(t, []string{"--help"}, "")
	if !strings.Contains(out, "from-json") {
		t.Fatalf("out=%q", out)
	}
	_, out, _ = runCLI(t, []string{"fmt", "-h"}, "")
	if !strings.Contains(out, "--sort-keys") {
		t.Fatalf("out=%q", out)
	}
	_, out, _ = runCLI(t, []string{"--version"}, "")
	if !strings.HasPrefix(out, "jpcl ") {
		t.Fatalf("out=%q", out)
	}
}

func TestSet(t *testing.T) {
	file := sampleFile(t, "[s]\na: 1\n")
	code, text, msg := runCLI(t, []string{"set", file, "s.b.c", "true"}, "")
	if code != 0 || !strings.Contains(text, "c: true") {
		t.Fatal(text, msg)
	}
	for _, bad := range []string{"false junk", "{"} {
		if code, _, _ := runCLI(t, []string{"set", "-w", file, "s.a", bad}, ""); code == 0 {
			t.Fatal(bad)
		}
	}
	if data, _ := os.ReadFile(file); string(data) != "[s]\na: 1\n" {
		t.Fatal(string(data))
	}
	code, _, msg = runCLI(t, []string{"set", "--raw", "-w", file, "s.a", "true"}, "")
	if code != 0 {
		t.Fatal(msg)
	}
	if _, out, _ := runCLI(t, []string{"get", file, "s.a"}, ""); out != "\"true\"\n" {
		t.Fatal(out)
	}
}
func TestFormats(t *testing.T) {
	for _, format := range []string{"ini", "yaml", "toml"} {
		source := "[server]\nname: \"alpha\"\n"
		code, out, msg := runCLI(t, []string{"to-" + format, "-"}, source)
		if code != 0 {
			t.Fatal(format, msg)
		}
		code, back, msg := runCLI(t, []string{"from-" + format, "-"}, out)
		if code != 0 || back != source {
			t.Fatal(format, back, msg)
		}
		if code, _, _ := runCLI(t, []string{"from-" + format, "-"}, "[bad"); code == 0 {
			t.Fatal(format)
		}
	}
}

func TestINILiterals(t *testing.T) {
	source := "[server]\nname=alpha\nflag=\"true\"\nnested={\"keys\":[null,true,9007199254740993,\"a#;\"]}\n"
	first, err := importText("ini", []byte(source))
	if err != nil {
		t.Fatal(err)
	}
	out, err := exportText("ini", []byte(first))
	if err != nil {
		t.Fatal(err)
	}
	back, err := importText("ini", []byte(out))
	if err != nil || back != first || !strings.Contains(out, "flag = \"true\"") || !strings.Contains(out, "[null,true,9007199254740993,") {
		t.Fatal(err, first, out, back)
	}
}

func TestIntegerConversions(t *testing.T) {
	for _, number := range []string{
		"9007199254740993",
		"-9223372036854775808",
		"9223372036854775809",
		"18446744073709551615",
		"18446744073709551616",
		"-12345678901234567890123456",
		strings.Repeat("9", 512),
	} {
		source := "id: " + number + "\n"
		for _, format := range []string{"json", "ini", "yaml"} {
			code, out, msg := runCLI(t, []string{"to-" + format, "-"}, source)
			if code != 0 {
				t.Fatal(format, msg)
			}
			code, back, msg := runCLI(t, []string{"from-" + format, "-"}, out)
			if code != 0 || back != source {
				t.Fatal(format, back, msg)
			}
		}
		code, out, msg := runCLI(t, []string{"set", "-", "id", number}, "")
		if code != 0 || out != source {
			t.Fatal(out, msg)
		}
	}
	for command, source := range map[string]string{
		"from-toml": "id=9223372036854775809",
		"to-toml":   "id: 9223372036854775809",
	} {
		if code, _, _ := runCLI(t, []string{command, "-"}, source); code == 0 {
			t.Fatal(command)
		}
	}
}

func TestYAMLTypes(t *testing.T) {
	source := `values: ["yes","no","on","off","true","false","null","~","01","2026-09-10","","12345678901234567890123456"]`
	yamlText, err := exportText("yaml", []byte(source))
	if err != nil {
		t.Fatal(err)
	}
	back, err := importText("yaml", []byte(yamlText))
	if err != nil {
		t.Fatal(err)
	}
	_, expected, _ := runCLI(t, []string{"fmt", "-"}, source)
	if back != expected {
		t.Fatal(back)
	}
	nested, err := importText("yaml", []byte("items: [{id: +9223372036854775809}, !!int 12345678901234567890123456]"))
	if err != nil || !strings.Contains(nested, "id: 9223372036854775809") || !strings.Contains(nested, "12345678901234567890123456") {
		t.Fatal(nested, err)
	}
}

func TestINIDuplicates(t *testing.T) {
	for _, source := range []string{
		"key=1\nkey=2",
		"[s]\nkey=1\nkey=1",
		"key=\nkey=",
		"[s]\na=1\n[s]\nb=2",
		"[DEFAULT]\na=1\n[DEFAULT]\nb=2",
	} {
		if _, err := importText("ini", []byte(source)); err == nil {
			t.Fatal(source)
		}
	}
}

func TestWholeFloatConversions(t *testing.T) {
	const source = "values: [1.0, -0.0]\n"
	for _, format := range []string{"json", "ini", "toml", "yaml"} {
		code, out, msg := runCLI(t, []string{"to-" + format, "-"}, source)
		if code != 0 {
			t.Fatal(format, msg)
		}
		code, back, msg := runCLI(t, []string{"from-" + format, "-"}, out)
		if code != 0 || back != source {
			t.Fatal(format, back, msg)
		}
	}
}

func TestSilentHas(t *testing.T) {
	for path, want := range map[string]int{
		"app.empty":  0,
		"app.flag":   0,
		"app.absent": 1,
	} {
		code, out, problem := runCLI(t, []string{"has", "-", path}, "[app]\nempty:\nflag: false\n")
		if code != want || out != "" || problem != "" {
			t.Fatal(path, code, out, problem)
		}
	}
}

func TestValidateJSON(t *testing.T) {
	code, out, problem := runCLI(t, []string{"validate", "-", "--json"}, "a: \xff")
	var report struct {
		Valid bool
		Error string
	}
	if code != 1 || problem != "" || json.Unmarshal([]byte(out), &report) != nil || report.Valid || report.Error == "" {
		t.Fatal(code, out, problem)
	}
}

func TestPointerAndInspection(t *testing.T) {
	const source = "b: [2]\n\"a.b\": {\"a/~\": null, enabled: false}\n"
	code, out, problem := runCLI(t, []string{"type", "--pointer", "-", "/a.b/a~1~0"}, source)
	if code != 0 || out != "null\n" || problem != "" {
		t.Fatal(code, out, problem)
	}
	code, out, problem = runCLI(t, []string{"keys", "-r", "--json", "-"}, source)
	if code != 0 || out != `["a\\.b","a\\.b.a/~","a\\.b.enabled","b"]`+"\n" || problem != "" {
		t.Fatal(code, out, problem)
	}
	code, out, problem = runCLI(t, []string{"set", "--pointer", "-", "/a.b/a~1~0", "42"}, source)
	if code != 0 || problem != "" {
		t.Fatal(code, out, problem)
	}
	code, out, problem = runCLI(t, []string{"get", "--pointer", "-", "/a.b/a~1~0"}, out)
	if code != 0 || out != "42\n" || problem != "" {
		t.Fatal(code, out, problem)
	}
}

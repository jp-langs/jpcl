// tui_test.go
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package cli

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gdamore/tcell/v2"
	"github.com/rivo/tview"
)

func TestKeyboardConversion(t *testing.T) {
	screen := tcell.NewSimulationScreen("UTF-8")
	if err := screen.Init(); err != nil {
		t.Fatal(err)
	}
	app := tview.NewApplication().SetScreen(screen)
	input := sampleFile(t, "[server]\nname: \"yes\"\nid: 9223372036854775809\n")
	output := filepath.Join(filepath.Dir(input), "test.yaml")
	showForm(app, "to-yaml", app.Stop)
	done := make(chan error, 1)
	go func() { done <- app.Run() }()
	key := func(code tcell.Key) { screen.InjectKey(code, 0, tcell.ModNone) }
	typePath := func(path string) {
		for _, symbol := range path {
			screen.InjectKey(tcell.KeyRune, symbol, tcell.ModNone)
		}
	}
	typePath(input)
	key(tcell.KeyTab)
	typePath(output)
	key(tcell.KeyTab)
	key(tcell.KeyEnter)
	key(tcell.KeyCtrlS)
	key(tcell.KeyEscape)
	key(tcell.KeyEscape)
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(5 * time.Second):
		app.Stop()
		t.Fatal("TUI did not exit")
	}
	data, err := os.ReadFile(output)
	if err != nil || !strings.Contains(string(data), `name: "yes"`) || !strings.Contains(string(data), "9223372036854775809") {
		t.Fatalf("%s %v", data, err)
	}
}

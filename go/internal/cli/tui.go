// tui.go
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package cli

import (
	"fmt"
	"github.com/jpcl-lang/jpcl/go/v2/internal/atomicfile"
	"os"
	"strings"

	"github.com/gdamore/tcell/v2"
	"github.com/rivo/tview"
)

func TUI() {
	if len(os.Args) > 1 {
		fmt.Println("usage: jptui")
		return
	}
	app := tview.NewApplication()
	menu := tview.NewList().ShowSecondaryText(false)
	menu.SetBorder(true).SetTitle(" JPCL • ↑↓ select • Enter open • Esc quit ")
	home := func() { app.SetRoot(center(menu, 62, len(registry)+4), true) }
	quit := func() { app.Stop() }
	menu.SetDoneFunc(quit)
	for _, action := range registry {
		if action.name == "type" || action.name == "keys" {
			continue
		}
		menu.AddItem(fmt.Sprintf("%-12s %s", action.name, action.help), "", 0, func() {
			showForm(app, action.name, home)
		})
	}
	menu.AddItem("Quit", "", 'q', quit)
	home()
	if err := app.Run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func center(widget tview.Primitive, width, height int) *tview.Flex {
	row := tview.NewFlex().AddItem(nil, 0, 1, false).AddItem(widget, width, 0, true).AddItem(nil, 0, 1, false)
	return tview.NewFlex().SetDirection(tview.FlexRow).AddItem(nil, 0, 1, false).AddItem(row, height, 0, true).AddItem(nil, 0, 1, false)
}

func showForm(app *tview.Application, name string, home func()) {
	form := tview.NewForm()
	form.SetBorder(true).SetTitle(" " + name + " • Tab move • Esc back ")
	input := tview.NewInputField().SetLabel("Input file")
	path := tview.NewInputField().SetLabel("Key path")
	value := tview.NewInputField().SetLabel("Value")
	raw := tview.NewCheckbox().SetLabel("Literal string")
	output := tview.NewInputField().SetLabel("Save as")
	form.AddFormItem(input)
	if name == "set" || name == "get" || name == "has" {
		form.AddFormItem(path)
	}
	if name == "set" {
		form.AddFormItem(value).AddFormItem(raw)
	}
	if name != "check" && name != "get" && name != "has" {
		form.AddFormItem(output)
	}
	back := func() { app.SetRoot(center(form, 70, form.GetFormItemCount()*2+7), true) }
	form.AddButton("Preview", func() {
		file := input.GetText()
		args := []string{name}
		if raw.IsChecked() {
			args = append(args, "--raw")
		}
		if file == "-" {
			file = "./-"
		}
		args = append(args, "--", file)
		if name == "get" || name == "has" || name == "set" {
			args = append(args, path.GetText())
		}
		if name == "set" {
			args = append(args, value.GetText())
		}
		var result, problem strings.Builder
		code := run(args, &result, &problem, strings.NewReader(""))
		if name == "has" && problem.Len() == 0 {
			if code == 0 {
				result.WriteString("Path exists")
			} else {
				result.WriteString("Path missing")
			}
			code = 0
		}
		preview := tview.NewTextView().SetText(result.String())
		preview.SetBorder(true).SetTitle(" Preview • ↑↓ scroll • Esc back ")
		target := output.GetText()
		if code != 0 {
			preview.SetTitle(" Error • Esc back ")
			preview.SetText(problem.String())
			target = ""
		} else if target != "" {
			preview.SetTitle(" Preview • Ctrl-S save (drops comments) • Esc back ")
		}
		preview.SetInputCapture(func(event *tcell.EventKey) *tcell.EventKey {
			switch event.Key() {
			case tcell.KeyEscape:
				back()
				return nil
			case tcell.KeyCtrlS:
				if target == "" {
					return nil
				}
				save := func() {
					if err := savePreview(target, result.String()); err != nil {
						preview.SetText(err.Error()).SetTitle(" Save failed • Esc back ")
					} else {
						preview.SetTitle(" Saved • Esc back ")
					}
					target = ""
					app.SetRoot(preview, true)
				}
				if _, err := os.Lstat(target); os.IsNotExist(err) {
					save()
					return nil
				}
				confirm := tview.NewModal().SetText("Replace " + tview.Escape(target) + "?").AddButtons([]string{"Cancel", "Replace"}).SetDoneFunc(func(index int, label string) {
					if index == 1 {
						save()
					} else {
						app.SetRoot(preview, true)
					}
				})
				app.SetRoot(confirm, true)
				return nil
			}
			return event
		})
		app.SetRoot(preview, true)
	}).AddButton("Back", home).SetCancelFunc(home)
	back()
}

func savePreview(target, text string) error {
	return atomicfile.Write(target, text)
}

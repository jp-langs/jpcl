// Tui.cs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

namespace Jpcl;

internal static class Tui
{
    private static readonly string[] Commands = [
        "check", "fmt", "get", "set",
        "to-json", "from-json",
        "to-yaml", "from-yaml",
        "to-ini", "from-ini",
        "to-toml", "from-toml",
        "Quit",
    ];

    public static int Run(string[] args, Func<string[], int> runCommand)
    {
        if (args.Length > 0)
        {
            Console.WriteLine("usage: jptui");
            return args is ["-h" or "--help"] ? 0 : 2;
        }
        if (Console.IsInputRedirected || Console.IsOutputRedirected)
        {
            Console.Error.WriteLine("jptui requires a terminal");
            return 1;
        }

        int selected = 0;
        Console.Write("\x1b[?1049h");
        Console.CursorVisible = false;
        Console.TreatControlCAsInput = true;
        try
        {
            while (true)
            {
                Draw("Configuration tools", Commands, selected, "↑↓ Select    Enter Open    Esc Quit");
                switch (Read().Key)
                {
                    case ConsoleKey.Escape or ConsoleKey.Q:
                        return 0;
                    case ConsoleKey.UpArrow:
                        selected = (selected + Commands.Length - 1) % Commands.Length;
                        break;
                    case ConsoleKey.Tab or ConsoleKey.DownArrow:
                        selected = (selected + 1) % Commands.Length;
                        break;
                    case ConsoleKey.Enter:
                        if (Commands[selected] == "Quit")
                            return 0;
                        Preview(Commands[selected], runCommand);
                        break;
                }
            }
        }
        catch (OperationCanceledException)
        {
            return 0;
        }
        finally
        {
            Console.TreatControlCAsInput = false;
            Console.ResetColor();
            Console.CursorVisible = true;
            Console.Write("\x1b[?1049l");
        }
    }

    private static ConsoleKeyInfo Read()
    {
        var key = Console.ReadKey(true);
        if (key.Key == ConsoleKey.C && key.Modifiers.HasFlag(ConsoleModifiers.Control))
            throw new OperationCanceledException();
        return key;
    }

    private static void Draw(string title, string[] rows, int index, string hint)
    {
        int height = Math.Max(1, Console.WindowHeight - 5);
        int width = Math.Max(1, Console.WindowWidth - 5);
        string Clean(string line) => new(line.Where(ch => !char.IsControl(ch)).Take(width).ToArray());
        Console.BackgroundColor = ConsoleColor.DarkBlue;
        Console.ForegroundColor = ConsoleColor.White;
        Console.Clear();
        Console.WriteLine($"  {Clean("JPCL / " + title)}\n");
        int first = Math.Max(0, index - height + 1);
        for (int row = first; row < Math.Min(first + height, rows.Length); row++)
        {
            Console.BackgroundColor = row == index ? ConsoleColor.DarkCyan : ConsoleColor.DarkBlue;
            Console.WriteLine($"  {Clean(rows[row]).PadRight(width)} ");
        }
        Console.BackgroundColor = ConsoleColor.DarkBlue;
        Console.SetCursorPosition(0, Math.Max(0, Console.WindowHeight - 2));
        Console.Write($"  {Clean(hint)}");
    }

    private static string? Prompt(string title)
    {
        string text = "";
        while (true)
        {
            Draw(title, [text + "▏"], 0, "Enter Continue    Esc Cancel");
            var key = Read();
            if (key.Key == ConsoleKey.Escape)
                return null;
            if (key.Key == ConsoleKey.Enter && text.Length > 0)
                return text;
            if (key.Key == ConsoleKey.Backspace && text.Length > 0)
                text = text[..^1];
            else if (!char.IsControl(key.KeyChar))
                text += key.KeyChar;
        }
    }

    private static void Preview(string command, Func<string[], int> runCommand)
    {
        if (Prompt($"{command} / Input file") is not string file)
            return;
        List<string> args = [command, "--", file == "-" ? "./-" : file];
        if (command is "get" or "set")
        {
            if (Prompt("Dotted path") is not string path)
                return;
            args.Add(path);
        }
        if (command == "set")
        {
            if (Prompt("New value (JSON)") is not string value)
                return;
            args.Add(value);
        }

        var stdout = Console.Out;
        var stderr = Console.Error;
        using var result = new StringWriter();
        int status;
        try
        {
            Console.SetOut(result);
            Console.SetError(result);
            status = runCommand(args.ToArray());
        }
        finally
        {
            Console.SetOut(stdout);
            Console.SetError(stderr);
        }
        int row = 0;
        string title = status == 0 ? "Preview" : "Error";
        string[] lines = result.ToString().Split('\n');
        while (true)
        {
            Draw(title, lines, row, status == 0 ? "↑↓ Scroll    S Save as    Esc Back" : "Esc Back");
            switch (Read().Key)
            {
                case ConsoleKey.Escape or ConsoleKey.Enter:
                    return;
                case ConsoleKey.DownArrow when row + 1 < lines.Length:
                    row++;
                    break;
                case ConsoleKey.UpArrow when row > 0:
                    row--;
                    break;
                case ConsoleKey.S when status == 0:
                    if (Prompt("Output file") is not string output)
                        break;
                    if (File.Exists(output))
                    {
                        Draw("Overwrite? Comments will be lost.", [output], 0, "Y Replace    Any other key Cancel");
                        if (Read().Key != ConsoleKey.Y)
                            break;
                    }
                    try
                    {
                        Jpcl.WriteText(output, result.ToString());
                        title = $"Saved {output}";
                    }
                    catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException)
                    {
                        title = error.Message;
                    }
                    break;
            }
        }
    }
}

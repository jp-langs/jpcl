// Program.cs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Reflection;
using System.Text;
using System.Text.Json;

namespace Jpcl;

internal static class Program
{
    private static readonly Encoding StrictUtf8 = new UTF8Encoding(false, true);

#if jpcli
    private const string CommandName = "jpcli";
#else
    private const string CommandName = "jpcl";
#endif

    private const string Usage = $"""
        usage: {CommandName} <command> [options]
          check (alias: validate) [-q|--quiet|--json] files...
          fmt [-w|--write] [--indent N] [--width N] [--sort-keys] files...
          keys [--json] [-r|--recursive] file [path]
          type file path
          has file path    silent, exit 0 if present or 1 if missing
          get [-r|--raw] file path
          to-json [-o|--output FILE] [--indent N] file
          from-json [-o|--output FILE] [--indent N] [--width N] [--sort-keys] file
          set [-w|--write] [-r|--raw] file path json-value
          to-yaml | to-ini | to-toml [-o FILE] file
          from-yaml | from-ini | from-toml [-o FILE] file
          tui         open the interactive editor
          --pointer   use /key paths with ~0 and ~1 escapes for keys, type, get, has and set
          -h, --help  show usage
          --version   show the version
        Use '-' for stdin. 'format' is an alias for 'fmt'.
        """;

    public static int Main(string[] args)
    {
        Console.InputEncoding = StrictUtf8;
        Console.OutputEncoding = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false);

#if jptui
        return Tui.Run(args, RunCommand);
#else
        return args is ["tui", ..] ? Tui.Run(args[1..], RunCommand) : RunCommand(args);
#endif
    }

    internal static int RunCommand(string[] args)
    {
        if (args.Length == 0)
            return UsageError("a command is required");
        if (args[0] is "-h" or "--help")
        {
            Console.WriteLine(Usage);
            return 0;
        }
        if (args[0] == "--version")
        {
            Console.WriteLine($"{CommandName} {Assembly.GetExecutingAssembly().GetName().Version!.ToString(3)}");
            return 0;
        }

        string command = args[0] switch
        {
            "format" => "fmt",
            "validate" => "check",
            _ => args[0],
        };
        if (command is not ("check" or "fmt" or "get" or "has" or "type" or "keys" or "to-json" or "from-json" or "set"
            or "to-yaml" or "from-yaml" or "to-toml" or "from-toml" or "to-ini" or "from-ini"))
            return UsageError($"unknown command '{command}'");

        try
        {
            Arguments options = Arguments.Parse(command, args);
            if (options.Help)
            {
                Console.WriteLine(Usage);
                return 0;
            }
            if (!options.ValidCount(command))
                return UsageError($"wrong number of arguments for '{command}'");

            if (command is "get" or "has" or "set" or "keys" or "type")
                options.ParsePath();
            if (options.Quiet && options.Json)
                return UsageError("--quiet and --json cannot be combined");
            if (command == "fmt" && options.Write && options.Files.Contains("-"))
                return UsageError("cannot rewrite stdin");
            if (options.Output == "")
                return UsageError("empty output path");
            if (options.Output is not (null or "-") && options.Files[0] != "-"
                && SamePath(options.Files[0], options.Output))
                return UsageError("output must differ from input");

            return command switch
            {
                "check" or "fmt" => ProcessFiles(command, options),
                "get" or "has" or "type" or "keys" => Query(options, command),
                "to-json" => Output(JsonConversion.Render(Read(options.Files[0]), options.Indent) + "\n", options),
                "from-json" => Output(Jpcl.Stringify(
                    JsonConversion.Parse(ReadText(options.Files[0])),
                    options.Format
                ), options),
                "set" => Set(options),
                _ => Output(Formats.Convert(command, ReadText(options.Files[0])), options),
            };
        }
        catch (ArgumentException error)
        {
            return UsageError(error.Message);
        }
        catch (Exception error) when (IsDocumentError(error))
        {
            Console.Error.WriteLine(error.Message);
            return 1;
        }
    }

    private static int UsageError(string message)
    {
        Console.Error.WriteLine(message);
        Console.Error.WriteLine(Usage);
        return 2;
    }

    private static bool IsDocumentError(Exception error) =>
        error is IOException or UnauthorizedAccessException or JpDecodeException
            or JpEncodeException or JsonException or OverflowException;

    private static string ReadText(string path)
    {
        try
        {
            if (path == "-")
                return Console.In.ReadToEnd();
            return StrictUtf8.GetString(File.ReadAllBytes(path));
        }
        catch (DecoderFallbackException error)
        {
            throw new IOException($"{path}: invalid UTF-8", error);
        }
    }

    private static Dictionary<string, object?> Read(string path) =>
        Jpcl.Parse(ReadText(path), new ParseOptions(Filename: path == "-" ? "<stdin>" : path));

    private static int ProcessFiles(string command, Arguments options)
    {
        int exitCode = 0;
        foreach (string path in options.Files)
        {
            try
            {
                if (options.Write)
                    Jpcl.CheckDestination(path);
                string input = ReadText(path);
                var document = Jpcl.Parse(input, new ParseOptions(Filename: path == "-" ? "<stdin>" : path));
                if (command == "check")
                {
                    if (options.Json)
                        Console.WriteLine(JsonSerializer.Serialize(new
                        {
                            file = path,
                            valid = true,
                        }));
                    else if (!options.Quiet)
                        Console.WriteLine($"ok  {path}");
                    continue;
                }

                string formatted = Jpcl.Stringify(document, options.Format);
                if (!options.Write || path == "-")
                    Console.Write(formatted);
                else if (input != formatted)
                {
                    Jpcl.WriteText(path, formatted);
                    Console.Error.WriteLine($"reformatted {path}");
                }
            }
            catch (Exception error) when (IsDocumentError(error))
            {
                if (options.Json)
                    Console.WriteLine(JsonSerializer.Serialize(new
                    {
                        file = path,
                        valid = false,
                        error = error.Message,
                    }));
                else
                    Console.Error.WriteLine(error.Message);
                exitCode = 1;
            }
        }
        return exitCode;
    }

    private static int Set(Arguments options)
    {
        var file = options.Files[0];
        if (options.Write && file == "-")
            return UsageError("cannot rewrite stdin");
        var root = Read(file);
        var target = root;
        var keys = options.Segments;
        foreach (var key in keys[..^1])
        {
            if (target.GetValueOrDefault(key) is null)
                target[key] = new Dictionary<string, object?>();
            if (target[key] is not Dictionary<string, object?> child)
                throw new JpEncodeException($"cannot descend into '{key}'");
            target = child;
        }
        target[keys[^1]] = options.Raw ? options.Files[2] : JsonConversion.ParseValue(options.Files[2]);
        string text = Jpcl.Stringify(root);
        if (options.Write)
            Jpcl.WriteText(file, text);
        else
            Console.Write(text);
        return 0;
    }

    private static int Query(Arguments options, string command)
    {
        object? value = Read(options.Files[0]);
        foreach (string segment in options.Segments)
        {
            if (value is Dictionary<string, object?> mapping && mapping.TryGetValue(segment, out value))
                continue;
            if (command != "has")
                Console.Error.WriteLine($"no such path: {options.Files[1]}");
            return 1;
        }

        switch (command)
        {
            case "type":
                Console.WriteLine(value switch
                {
                    null => "null",
                    string => "string",
                    bool => "boolean",
                    long or System.Numerics.BigInteger => "integer",
                    double => "float",
                    List<object?> => "array",
                    Dictionary<string, object?> => "object",
                    _ => throw new JpEncodeException("unknown value type"),
                });
                break;
            case "keys":
                if (value is not Dictionary<string, object?> fields)
                    throw new JpEncodeException("keys requires an object");
                var names = Keys(fields, options.Recursive, "");
                if (options.Json)
                    Console.WriteLine(JsonSerializer.Serialize(names));
                else
                    foreach (string name in names)
                        Console.WriteLine(name.Replace("\n", "\\n").Replace("\r", "\\r"));
                break;
            case "get":
                Console.WriteLine(options.Raw && value is string text ? text : JsonConversion.Render(value, 2));
                break;
        }
        return 0;
    }

    private static readonly IComparer<byte[]> Utf8Order = Comparer<byte[]>.Create(
        (left, right) => left.AsSpan().SequenceCompareTo(right)
    );

    private static IEnumerable<string> Keys(
        Dictionary<string, object?> fields,
        bool recursive,
        string prefix)
    {
        foreach (string key in fields.Keys.OrderBy(key => StrictUtf8.GetBytes(key), Utf8Order))
        {
            string path = recursive ? prefix + key.Replace("\\", "\\\\").Replace(".", "\\.") : key;
            yield return path;
            if (recursive && fields[key] is Dictionary<string, object?> nested)
                foreach (string child in Keys(nested, true, path + "."))
                    yield return child;
        }
    }

    private static bool SamePath(string input, string output)
    {
        if (File.Exists(input) && File.Exists(output))
            return FileIdentity.Read(input) == FileIdentity.Read(output);

        return string.Equals(Path.GetFullPath(input), Path.GetFullPath(output),
            OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal);
    }

    private static int Output(string text, Arguments options)
    {
        if (options.Output is null or "-")
            Console.Write(text);
        else
            Jpcl.WriteText(options.Output, text);
        return 0;
    }

    private sealed class Arguments
    {
        public List<string> Files { get; } = [];
        public bool Help { get; private set; }
        public bool Recursive { get; private set; }
        public bool Pointer { get; private set; }
        public string[] Segments { get; private set; } = [];
        public bool Json { get; private set; }
        public bool Quiet { get; private set; }
        public bool Write { get; private set; }
        public bool Raw { get; private set; }
        public int Indent { get; private set; } = 2;
        public int Width { get; private set; } = 88;
        public bool SortKeys { get; private set; }
        public string? Output { get; private set; }
        public StringifyOptions Format => new(Indent, Width, SortKeys);

        public bool ValidCount(string command) => command switch
        {
            "check" or "fmt" => Files.Count > 0,
            "keys" => Files.Count is 1 or 2,
            "get" or "has" or "type" => Files.Count == 2,
            "set" => Files.Count == 3,
            _ => Files.Count == 1,
        };

        public void ParsePath()
        {
            if (Files.Count == 1)
                return;

            string path = Files[1];
            if (Pointer && !path.StartsWith('/'))
                throw new ArgumentException("pointer must start with /");
            Segments = Pointer ? path[1..].Split('/') : path.Split('.');
            if (Segments.Any(string.IsNullOrEmpty))
                throw new ArgumentException("empty key in path");
            if (!Pointer)
                return;

            for (int index = 0; index < Segments.Length; index++)
            {
                string part = Segments[index];
                if (System.Text.RegularExpressions.Regex.IsMatch(part, "~(?![01])"))
                    throw new ArgumentException("invalid pointer escape");
                Segments[index] = part.Replace("~1", "/").Replace("~0", "~");
            }
        }

        public static Arguments Parse(string command, string[] args)
        {
            Arguments options = new();
            bool positionalOnly = false;
            bool canFormat = command is "fmt" or "from-json";
            for (int index = 1; index < args.Length; index++)
            {
                string argument = args[index];
                bool negativeValue = command == "set" && options.Files.Count == 2
                    && argument is ['-', >= '0' and <= '9', ..];
                if (positionalOnly || negativeValue || argument == "-" || !argument.StartsWith('-'))
                {
                    options.Files.Add(argument);
                    continue;
                }
                if (argument == "--")
                {
                    positionalOnly = true;
                    continue;
                }

                string[] parts = argument.Split('=', 2);
                string flag = parts[0];
                switch (flag)
                {
                    case "-h" or "--help" when parts.Length == 1:
                        options.Help = true;
                        return options;
                    case "--pointer" when parts.Length == 1 && command is ("get" or "set" or "has" or "type" or "keys"):
                        options.Pointer = true;
                        break;
                    case "-r" or "--recursive" when command == "keys" && parts.Length == 1:
                        options.Recursive = true;
                        break;
                    case "--json" when command is ("check" or "keys") && parts.Length == 1:
                        options.Json = true;
                        break;
                    case "-q" or "--quiet" when command == "check" && parts.Length == 1:
                        options.Quiet = true;
                        break;
                    case "-w" or "--write" when (command is "fmt" or "set") && parts.Length == 1:
                        options.Write = true;
                        break;
                    case "-r" or "--raw" when (command is "get" or "set") && parts.Length == 1:
                        options.Raw = true;
                        break;
                    case "--sort-keys" when canFormat && parts.Length == 1:
                        options.SortKeys = true;
                        break;
                    case "--width" when canFormat:
                        options.Width = NonNegative(ReadOption(args, ref index, parts), flag);
                        break;
                    case "--indent" when canFormat || command == "to-json":
                        options.Indent = NonNegative(ReadOption(args, ref index, parts), flag);
                        break;
                    case "-o" or "--output" when command.StartsWith("to-") || command.StartsWith("from-"):
                        options.Output = ReadOption(args, ref index, parts);
                        break;
                    default:
                        throw new ArgumentException($"unknown option '{argument}' for '{command}'");
                }
            }
            return options;
        }

        private static string ReadOption(string[] args, ref int index, string[] parts)
        {
            if (parts.Length == 2)
                return parts[1];
            if (++index < args.Length)
                return args[index];
            throw new ArgumentException($"missing value for '{parts[0]}'");
        }

        private static int NonNegative(string value, string flag)
        {
            if (int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out int number))
                return number;
            throw new ArgumentException($"'{flag}' requires a non-negative integer");
        }
    }
}

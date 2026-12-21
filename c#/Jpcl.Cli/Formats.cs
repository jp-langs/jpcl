// Formats.cs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

using System.Text;
using System.Text.Json;
using Tomlyn;
using Tomlyn.Model;
using YamlDotNet.Serialization;
using Document = System.Collections.Generic.Dictionary<string, object?>;

namespace Jpcl;

internal static class Formats
{
    public static string Convert(string command, string text)
    {
        try
        {
            return command switch
            {
                "from-ini" => Jpcl.Stringify(ParseIni(text)),
                "from-yaml" => Jpcl.Stringify(ParseYaml(text)),
                "from-toml" => Jpcl.Stringify(JsonConversion.Parse(JsonSerializer.Serialize(Toml.ToModel(text)))),
                "to-ini" => WriteIni(Jpcl.Parse(text)),
                "to-yaml" => new SerializerBuilder()
                    .WithQuotingNecessaryStrings()
                    .Build().Serialize(Jpcl.Parse(text)),
                "to-toml" => Toml.FromModel(ToToml(Jpcl.Parse(text))),
                _ => throw new ArgumentException("unknown conversion"),
            };
        }
        catch (Exception error) when (error is not OutOfMemoryException)
        {
            throw new JpEncodeException($"{command}: {error.Message}");
        }
    }

    private static Document ParseYaml(string text)
    {
        var input = new DeserializerBuilder()
            .WithAttemptingUnquotedStringTypeDeserialization()
            .WithDuplicateKeyChecking()
            .Build().Deserialize<object>(text);
        return JsonConversion.Parse(JsonSerializer.Serialize(input));
    }

    private static object ToToml(object? value)
    {
        switch (value)
        {
            case null:
                throw new JpEncodeException("TOML cannot represent null");
            case Document document:
                var table = new TomlTable();
                foreach (var (key, item) in document)
                    table[key] = ToToml(item);
                return table;
            case List<object?> items:
                var array = new TomlArray();
                foreach (var item in items)
                    array.Add(ToToml(item));
                return array;
            case System.Numerics.BigInteger integer:
                return checked((long)integer);
            default:
                return value;
        }
    }

    private static Document ParseIni(string text)
    {
        Document root = new();
        var current = root;
        foreach (var raw in text.Split('\n'))
        {
            string line = raw.Trim();
            if (line.Length == 0 || line[0] is '#' or ';')
                continue;
            if (line.StartsWith('[') && line.EndsWith(']'))
            {
                current = new();
                root.Add(Key(line[1..^1].Trim()), current);
                continue;
            }
            var split = line.IndexOf('=');
            if (split < 1)
                throw new FormatException("expected key=value in INI");
            var name = Key(line[..split].Trim());
            var value = line[(split + 1)..].Trim();
            try
            {
                current.Add(name, JsonConversion.ParseValue(value));
            }
            catch (JsonException)
            {
                current.Add(name, value);
            }
        }
        return root;
    }

    private static string Key(string name) =>
        name.Length == 0 || name.Trim() != name || name.IndexOfAny(['[', ']', '=', '\r', '\n', ';', '#']) >= 0
            ? throw new FormatException($"invalid INI key '{name}'")
            : name;

    private static string WriteIni(Document root)
    {
        StringBuilder output = new();
        void Write(string key, object? value)
        {
            var literal = JsonConversion.Render(value, 0).Replace("\n", "");
            output.AppendLine($"{Key(key)}={literal}");
        }
        foreach (var (name, item) in root)
            if (item is not Document)
                Write(name, item);
        foreach (var (section, item) in root)
        {
            if (item is not Document fields)
                continue;
            output.AppendLine($"[{Key(section)}]");
            foreach (var (key, value) in fields)
                Write(key, value);
        }
        return output.ToString();
    }
}

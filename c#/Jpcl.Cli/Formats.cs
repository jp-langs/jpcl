// Formats.cs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Numerics;
using System.Text;
using System.Text.Json;
using Tomlyn;
using Tomlyn.Model;
using Tomlyn.Syntax;
using YamlDotNet.Core;
using YamlDotNet.Core.Events;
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
                "from-toml" => Jpcl.Stringify(ParseToml(text)),
                "to-ini" => WriteIni(Jpcl.Parse(text)),
                "to-yaml" => new SerializerBuilder()
                    .WithTypeConverter(new YamlScalarWriter())
                    .WithMaximumRecursion(Parser.MaxDepth + 2)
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

    private static Document ParseToml(string text)
    {
        var syntax = Toml.Parse(text);
        if (syntax.HasErrors)
            throw new FormatException(syntax.Diagnostics.ToString());

        // Tomlyn accepts some unsigned radix literals as negative signed values.
        foreach (var number in syntax.Descendants().OfType<IntegerValueSyntax>())
        {
            if (Numbers.Interpret(number.Token!.Text!) is not long exact || exact != number.Value)
                throw new OverflowException("TOML integer outside signed 64-bit range");
        }
        return JsonConversion.Parse(JsonSerializer.Serialize(Toml.ToModel(syntax)));
    }

    private static Document ParseYaml(string text)
    {
        return new DeserializerBuilder()
            .WithNodeDeserializer(new YamlNumberReader())
            .WithAttemptingUnquotedStringTypeDeserialization()
            .WithNodeTypeResolver(new YamlTypes())
            .WithDuplicateKeyChecking()
            .Build().Deserialize<Document>(text)
            ?? throw new FormatException("expected a YAML mapping");
    }

    private sealed class YamlScalarWriter : IYamlTypeConverter
    {
        public bool Accepts(Type type) =>
            type == typeof(BigInteger) || type == typeof(string) || type == typeof(double);

        public object ReadYaml(IParser parser, Type type, ObjectDeserializer nested) =>
            throw new NotSupportedException();

        public void WriteYaml(IEmitter emitter, object? value, Type type, ObjectSerializer nested)
        {
            if (value is double floating)
            {
                string literal = floating switch
                {
                    double.PositiveInfinity => ".inf",
                    double.NegativeInfinity => "-.inf",
                    double.NaN => ".nan",
                    _ => Numbers.FormatFloat(floating),
                };
                emitter.Emit(new Scalar(literal));
            }
            else if (value is BigInteger integer)
                emitter.Emit(new Scalar(integer.ToString(CultureInfo.InvariantCulture)));
            else
                emitter.Emit(new Scalar(null, null, (string)value!, ScalarStyle.DoubleQuoted, false, true));
        }
    }

    // Keep nested mappings compatible with Writer and let YamlNumberReader
    // resolve explicit !!int tags before YamlDotNet narrows their values.
    private sealed class YamlTypes : INodeTypeResolver
    {
        public bool Resolve(NodeEvent? node, ref Type currentType)
        {
            if (node is MappingStart && currentType == typeof(object))
                currentType = typeof(Document);
            else if (node is not Scalar || node.Tag != "tag:yaml.org,2002:int")
                return false;
            return true;
        }
    }

    private sealed class YamlNumberReader : INodeDeserializer
    {
        public bool Deserialize(
            IParser parser,
            Type expectedType,
            Func<IParser, Type, object?> nested,
            out object? value,
            ObjectDeserializer rootDeserializer)
        {
            value = null;
            if (expectedType != typeof(object) ||
                !parser.Accept<Scalar>(out var scalar))
                return false;

            bool taggedInteger = scalar.Tag == "tag:yaml.org,2002:int";
            if (!taggedInteger && (!scalar.Tag.IsEmpty || scalar.Style != ScalarStyle.Plain))
                return false;

            value = Numbers.Interpret(scalar.Value);
            if (taggedInteger && value is not (long or BigInteger))
                throw new FormatException("invalid YAML integer");
            if (value is not (long or double or BigInteger))
                return false;
            parser.MoveNext();
            return true;
        }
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

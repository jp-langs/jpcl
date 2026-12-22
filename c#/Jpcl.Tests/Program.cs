// Jpcl.Tests/Program.cs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

using System.Numerics;
using Jpcl;
using Jp = Jpcl.Jpcl;

static void Equal(object expected, object? actual)
{
    if (!expected.Equals(actual))
        throw new Exception($"Expected {expected} ({expected.GetType()}), got {actual} ({actual?.GetType()})");
}

static void Reject(string command, string input)
{
    try
    {
        Formats.Convert(command, input);
    }
    catch (JpEncodeException)
    {
        return;
    }
    throw new Exception($"{command} accepted {input}");
}

var huge = BigInteger.Pow(10, 500) + 1;
var source = $"id: {huge}\narray: [-{huge}]";
var yaml = Formats.Convert("to-yaml", source);
var output = Jp.Parse(Formats.Convert("from-yaml", yaml));
Equal(huge, output["id"]);
Equal(-huge, ((List<object?>)output["array"]!)[0]);

foreach (var scalar in new[] { $"{huge}", $"!!int {huge}", $"!!int '{huge}'" })
    Equal(huge, Jp.Parse(Formats.Convert("from-yaml", $"id: {scalar}"))["id"]);

Equal(huge.ToString(), Jp.Parse(Formats.Convert("from-yaml", $"id: !!str {huge}"))["id"]);
Equal(long.MinValue, Jp.Parse($"id: {long.MinValue}")["id"]);
Equal(long.MaxValue, Jp.Parse("id: 0x7fff_ffff_ffff_ffff")["id"]);
Equal(long.MinValue, Jp.Parse(Formats.Convert("from-toml", $"id = {long.MinValue}"))["id"]);

Reject("from-yaml", "id: !!int 1.5");
Reject("from-yaml", "id: 1\nid: 2");
Reject("from-ini", "[app]\nid=1\nid=2");
Reject("from-toml", "id = [0xffffffffffffffff]");
Reject("to-toml", source);

const string duplicate = "id: 1\nid: 2";
Equal(1L, Jp.Parse(duplicate, new ParseOptions(DuplicateKeys.First))["id"]);
Equal(2L, Jp.Parse(duplicate, new ParseOptions(DuplicateKeys.Last))["id"]);
string testFile = Path.GetTempFileName();
var savedOutput = Console.Out;
try
{
    File.WriteAllText(testFile, "root: {\"a.b\": null, \"x/y\": 1.0}");
    using var outputText = new StringWriter();
    Console.SetOut(outputText);
    Equal(0, Jpcl.Program.RunCommand(["keys", "--recursive", testFile]));
    Equal(0, Jpcl.Program.RunCommand(["type", "--pointer", testFile, "/root/x~1y"]));
    Equal("root\nroot.a\\.b\nroot.x/y\nfloat\n", outputText.ToString().ReplaceLineEndings("\n"));
    Equal(0, Jpcl.Program.RunCommand(["set", "-w", "--pointer", testFile, "/root/a.b/id", huge.ToString()]));
    Equal(0, Jpcl.Program.RunCommand(["has", "--pointer", testFile, "/root/a.b/id"]));
}
finally
{
    Console.SetOut(savedOutput);
    File.Delete(testFile);
}
Console.WriteLine("C# regression checks passed");

// Ini.java
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package gay.doughmination.jpcl.cli;

import gay.doughmination.jpcl.JPException;
import gay.doughmination.jpcl.JPObject;
import gay.doughmination.jpcl.Jpcl;
import gay.doughmination.jpcl.Value;

/** Case-sensitive INI with JSON values and literal section names. */
final class Ini {
    private Ini() {
    }

    private static String key(String name) throws JPException {
        if (name.isBlank() || !name.equals(name.strip()) || name.chars().anyMatch(ch -> "[]=\r\n;#".indexOf(ch) >= 0)) {
            throw new JPException("invalid INI name: " + name);
        }
        return name;
    }

    private static void insert(JPObject fields, String name, Value value) throws JPException {
        if (fields.containsKey(name)) {
            throw new JPException("duplicate INI name: " + name);
        }
        fields.put(key(name), value);
    }

    static JPObject parse(String input) throws JPException {
        JPObject root = new JPObject();
        JPObject fields = root;
        for (String raw : input.replaceFirst("^\uFEFF", "").lines().toList()) {
            String line = raw.strip();
            if (line.isEmpty() || line.startsWith(";") || line.startsWith("#")) {
                continue;
            }
            if (line.startsWith("[") && line.endsWith("]")) {
                fields = new JPObject();
                insert(root, line.substring(1, line.length() - 1).strip(), fields);
                continue;
            }
            int split = line.indexOf('=');
            if (split < 1) {
                throw new JPException("expected key=value in INI");
            }
            String literal = line.substring(split + 1).strip();
            Value value;
            try {
                value = Jpcl.fromJson(literal);
            } catch (JPException unquoted) {
                value = Value.of(literal);
            }
            insert(fields, line.substring(0, split).strip(), value);
        }
        return root;
    }

    private static void entry(StringBuilder out, String name, Value value) throws JPException {
        String literal = Jpcl.toJson(value, 0).replace("\n", "");
        out.append(key(name)).append('=').append(literal).append('\n');
    }

    static String render(JPObject root) throws JPException {
        StringBuilder out = new StringBuilder();
        for (var pair : root) {
            if (!(pair.getValue() instanceof JPObject)) {
                entry(out, pair.getKey(), pair.getValue());
            }
        }
        for (var pair : root) {
            if (pair.getValue() instanceof JPObject fields) {
                out.append('[').append(key(pair.getKey())).append("]\n");
                for (var field : fields) {
                    entry(out, field.getKey(), field.getValue());
                }
            }
        }
        return out.toString();
    }
}

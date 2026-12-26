//! What people write who know other languages, and what they find here instead. Nobody looks at this before something is wrong, so every
//! word in here may still be somebody's own name.
const std = @import("std");

/// Words that begin or join something elsewhere.
pub fn sentenceFor(word: []const u8) ?[]const u8 {
    return sentences.get(word);
}

const sentences = std.StaticStringMap([]const u8).initComptime(.{
    .{ "func", function },
    .{ "function", function },
    .{ "fun", function },
    .{ "def", function },
    .{ "lambda", without_name },
    .{ "class", "a type of your own is a struct" },
    .{ "record", "a type of your own is a struct" },
    .{ "trait", "what several types can answer is an interface" },
    .{ "protocol", "what several types can answer is an interface" },
    .{ "implements", follows },
    .{ "extends", follows },
    .{ "where", "what a T can do stands behind it: <T: Shape>" },
    .{ "typealias", "a type has only its own name" },
    .{ "typedef", "a type has only its own name" },
    .{ "elif", "write else if" },
    .{ "elseif", "write else if" },
    .{ "elsif", "write else if" },
    .{ "switch", "match looks at each case: match card { ace => 11, ... }, one on each line" },
    .{ "case", "in a match, nothing stands before a case: ace => 11" },
    .{ "default", "in a match, else answers whatever is left" },
    .{ "foreach", loop },
    .{ "loop", "write while true" },
    .{ "do", "write while true, and break where it ends" },
    .{ "until", "write while with the opposite" },
    .{ "unless", "write if with the opposite" },
    .{ "throw", failing },
    .{ "raise", failing },
    .{ "throws", "a function that may fail says so behind what it gives: -> int!" },
    .{ "except", "catch why { ... } stands behind what may fail" },
    .{ "finally", "defer does something at the end" },
    .{ "await", "wait stands before whatever takes long" },
    .{ "async", "a function that waits needs no word for that" },
    .{ "yield", "a function gives everything at once, as a list" },
    .{ "and", "write &&" },
    .{ "or", "write ||" },
    .{ "not", "write !" },
    .{ "is", "write ==, or as? to ask for a type" },
    .{ "new", "Shop() makes one, without a word before it" },
    .{ "mut", "var can change, and let cannot" },
    .{ "val", "write let" },
    .{ "public", hidden },
    .{ "private", hidden },
    .{ "export", hidden },
    .{ "static", "what belongs to no value stands outside of the struct" },
    .{ "from", import },
    .{ "use", import },
    .{ "include", import },
    .{ "require", import },
    .{ "nil", missing },
    .{ "None", missing },
    .{ "undefined", missing },
    .{ "nullptr", missing },
    .{ "True", "write true" },
    .{ "False", "write false" },
    .{ "this", "write self, or only the name of what is in it" },
    .{ "len", "a list has a count: names.count" },
    .{ "assert", "write if !isRight { crash(\"why\") }" },
    .{ "panic", "crash(\"why\") stops the program" },
    .{ "console", "write print" },
    .{ "Math", "import math.* has these, and min and max are always there" },
    .{ "toString", "a text takes in any value: \"{value}\"" },
    .{ "to_string", "a text takes in any value: \"{value}\"" },
});

const function = "a function begins with fn";
const without_name = "a function without a name is written n => n + 1, or (a, b) => a + b";
const follows = "write struct Circle: Shape";
const loop = "write for name in names";
const failing = "write fail, as in fail Failure(\"why\")";
const hidden = "pub lets other modules use it, and without that they cannot";
const import = "write import file";
const missing = "write null";

/// The names of what others call something else. Only the first that is there is meant.
pub fn namesFor(word: []const u8) []const []const u8 {
    return names.get(word) orelse &.{};
}

const names = std.StaticStringMap([]const []const u8).initComptime(.{
    .{ "length", &.{ "count", "letters" } },
    .{ "len", &.{ "count", "letters" } },
    .{ "size", &.{ "count", "letters" } },
    .{ "count", &.{"letters"} },
    .{ "chars", &.{"letters"} },
    .{ "push", &.{"append"} },
    .{ "add", &.{"append"} },
    .{ "pop", &.{"removeLast"} },
    .{ "drop", &.{"skip"} },
    .{ "dropFirst", &.{"skip"} },
    .{ "slice", &.{ "skip", "take" } },
    .{ "prefix", &.{"take"} },
    .{ "empty", &.{"isEmpty"} },
    .{ "includes", &.{"contains"} },
    .{ "has", &.{"contains"} },
    .{ "indexOf", &.{"index"} },
    .{ "forEach", &.{"map"} },
    .{ "some", &.{"any"} },
    .{ "every", &.{"all"} },
    .{ "where", &.{"filter"} },
    .{ "min", &.{"smallest"} },
    .{ "max", &.{"largest"} },
    .{ "sort", &.{"sorted"} },
    .{ "reverse", &.{"reversed"} },
    .{ "join", &.{"joined"} },
    .{ "strip", &.{"trimmed"} },
    .{ "trim", &.{"trimmed"} },
    .{ "lower", &.{"lowercased"} },
    .{ "toLowerCase", &.{"lowercased"} },
    .{ "upper", &.{"uppercased"} },
    .{ "toUpperCase", &.{"uppercased"} },
    .{ "replace", &.{"replaced"} },
    .{ "padStart", &.{"paddedStart"} },
    .{ "padEnd", &.{"paddedEnd"} },
    .{ "println", &.{"print"} },
    .{ "printf", &.{"print"} },
    .{ "echo", &.{"print"} },
    .{ "str", &.{"string"} },
    .{ "String", &.{"string"} },
    .{ "text", &.{"string"} },
    .{ "double", &.{"float"} },
    .{ "number", &.{"float"} },
    .{ "integer", &.{"int"} },
    .{ "boolean", &.{"bool"} },
    .{ "byte", &.{"u8"} },
    .{ "sqrt", &.{"sqrt"} },
});

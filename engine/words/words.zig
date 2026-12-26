//! A command line, read into the fields of structs. An option is called like its field: `bots: u32` is the number behind `--bots`, and
//! `blind: bool` is true when `--blind` is there. A type of its own says with `parse` what a word means, or with `add` when the option may
//! come several times. All other fields are no options.
const std = @import("std");

/// Gives each option to all of `targets` that know it. What none of them knows is a mistake.
pub fn read(targets: anytype, words: []const [:0]const u8) !void {
    var rest = words;
    while (rest.len > 0) {
        const name = nameIn(rest[0]) orelse return complain(rest[0]);
        var length: ?usize = null;
        inline for (targets) |target| length = lengthOf(std.meta.Child(@TypeOf(target)), name) orelse length;

        const used = 1 + (length orelse return complain(rest[0]));
        if (used > rest.len) return complain(rest[0]);
        inline for (targets) |target| give(target, name, rest[used - 1]) catch return complain(rest[used - 1]);
        rest = rest[used..];
    }
}

/// Adds all words but these options, each with the word behind it.
pub fn addWithout(gpa: std.mem.Allocator, to: *std.ArrayList([]const u8), words: []const []const u8, names: []const []const u8) !void {
    var is_behind = false;
    for (words) |word| {
        const name = nameIn(word) orelse "";
        const is_one = for (names) |unwanted| {
            if (std.mem.eql(u8, name, unwanted)) break true;
        } else false;
        if (!is_one and !is_behind) try to.append(gpa, word);
        is_behind = is_one;
    }
}

/// Nothing for a word that is not the name of an option.
pub fn nameIn(word: []const u8) ?[]const u8 {
    return if (std.mem.startsWith(u8, word, "--")) word[2..] else null;
}

/// How many words follow this option. Nothing when there is no such option.
pub fn lengthOf(comptime Target: type, name: []const u8) ?usize {
    inline for (comptime std.meta.fieldNames(Target)) |field| {
        const length = comptime lengthFor(@FieldType(Target, field));
        if (length != null and std.mem.eql(u8, field, name)) return length;
    }
    return null;
}

fn lengthFor(comptime Value: type) ?usize {
    return switch (@typeInfo(Value)) {
        .bool => 0,
        .int, .float => 1,
        .pointer => if (Value == []const u8 or Value == [:0]const u8) 1 else null,
        .optional => |maybe| lengthFor(maybe.child),
        .@"struct" => if (@hasDecl(Value, "parse") or @hasDecl(Value, "add")) 1 else null,
        else => null,
    };
}

fn give(target: anytype, name: []const u8, word: [:0]const u8) !void {
    const Target = std.meta.Child(@TypeOf(target));
    inline for (comptime std.meta.fieldNames(Target)) |field| {
        const is_option = comptime lengthFor(@FieldType(Target, field)) != null;
        if (is_option) if (std.mem.eql(u8, field, name)) return put(&@field(target, field), word);
    }
}

fn put(place: anytype, word: [:0]const u8) !void {
    const Value = std.meta.Child(@TypeOf(place));
    const gathers = comptime @typeInfo(Value) == .@"struct" and @hasDecl(Value, "add");
    if (gathers) try place.add(word) else place.* = try valueOf(Value, word);
}

fn valueOf(comptime Value: type, word: [:0]const u8) !Value {
    return switch (@typeInfo(Value)) {
        .bool => true,
        .int => std.fmt.parseInt(Value, word, 10),
        .float => std.fmt.parseFloat(Value, word),
        .optional => |maybe| try valueOf(maybe.child, word),
        .@"struct" => Value.parse(word),
        else => word,
    };
}

fn complain(word: []const u8) error{UnknownOption} {
    if (!std.mem.eql(u8, word, "--help")) std.debug.print("\"{s}\" is not understood here\n\n", .{word});
    return error.UnknownOption;
}

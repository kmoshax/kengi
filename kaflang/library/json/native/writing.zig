//! Values as JSON. What they are is known while compiling.
const std = @import("std");
const core = @import("core");
const Text = core.Text;
const Stringify = std.json.Stringify;
const Error = Stringify.Error;

pub fn write(value: anytype, indent: i64) Text {
    var made: std.Io.Writer.Allocating = .init(core.lasting);
    defer made.deinit();
    var out: Stringify = .{ .writer = &made.writer, .options = .{ .whitespace = spaces(indent) } };
    one(&out, value) catch @panic("there is no memory left");
    return Text.of(made.written());
}

fn spaces(indent: i64) @FieldType(Stringify.Options, "whitespace") {
    return switch (indent) {
        0 => .minified,
        1 => .indent_1,
        2 => .indent_2,
        3 => .indent_3,
        4 => .indent_4,
        8 => .indent_8,
        else => core.crash("JSON is moved in by 0, 1, 2, 3, 4 or 8 spaces"),
    };
}

fn one(out: *Stringify, value: anytype) Error!void {
    const Value = @TypeOf(value);
    if (Value == Text) return text(out, value.slice());
    if (Value == u21) {
        const letter = core.join(.{value});
        defer core.discard(letter);
        return text(out, letter.slice());
    }

    switch (@typeInfo(Value)) {
        .int => try out.print("{d}", .{value}),
        .float => try decimal(out, value),
        .bool => try out.write(value),
        .optional => if (value) |inside| try one(out, inside) else try out.write(null),
        .array => try several(out, &value),
        .vector => |vector| {
            const parts: [vector.len]vector.child = value;
            try several(out, &parts);
        },
        .@"enum" => try out.write(@tagName(value)),
        .@"union" => switch (value) {
            inline else => |inside, tag| {
                if (@TypeOf(inside) == void) return out.write(@tagName(tag));
                try out.beginObject();
                try out.objectField(@tagName(tag));
                try fields(out, inside);
                try out.endObject();
            },
        },
        .@"struct" => |info| {
            if (@hasDecl(Value, "is_raw_json")) return out.print("{s}", .{value.json.slice()});
            if (@hasDecl(Value, "is_list")) return several(out, value.items);
            if (@hasDecl(Value, "is_map") or @hasDecl(Value, "is_each_case")) return pairs(out, value);
            if (!info.is_tuple) return fields(out, value);

            try out.beginArray();
            inline for (value) |part| try one(out, part);
            try out.endArray();
        },
        else => comptime unreachable,
    }
}

fn text(out: *Stringify, letters: []const u8) Error!void {
    const whole = Whole.of(letters);
    defer whole.drop();
    try out.write(whole.letters);
}

/// JSON is UTF-8, so what is broken in a text becomes the letter that stands for that.
const Whole = struct {
    letters: []const u8,
    is_own: bool = false,

    fn of(letters: []const u8) Whole {
        if (std.unicode.utf8ValidateSlice(letters)) return .{ .letters = letters };
        const mended = std.fmt.allocPrint(core.lasting, "{f}", .{std.unicode.fmtUtf8(letters)}) catch @panic("there is no memory left");
        return .{ .letters = mended, .is_own = true };
    }

    fn drop(self: Whole) void {
        if (self.is_own) core.lasting.free(self.letters);
    }
};

/// The fewest digits that are read as the same number again.
fn decimal(out: *Stringify, value: anytype) Error!void {
    if (!std.math.isFinite(value)) core.crash("JSON has no way to write a number that is endless or none");
    const size = @abs(value);
    const is_short = size == 0 or (size >= 1e-6 and size < 1e21);
    if (is_short) try out.print("{d}", .{value}) else try out.print("{e}", .{value});
}

fn several(out: *Stringify, items: anytype) Error!void {
    try out.beginArray();
    for (items) |item| try one(out, item);
    try out.endArray();
}

fn pairs(out: *Stringify, map: anytype) Error!void {
    try out.beginObject();
    for (map.keySlice(), map.valueSlice()) |key, value| {
        const written = core.join(.{key});
        defer core.discard(written);
        const name = Whole.of(written.slice());
        defer name.drop();
        try out.objectField(name.letters);
        try one(out, value);
    }
    try out.endObject();
}

fn fields(out: *Stringify, value: anytype) Error!void {
    try out.beginObject();
    inline for (@typeInfo(@TypeOf(value)).@"struct".field_names) |name| {
        const field = core.reached(@field(value, name));
        const is_missing = @typeInfo(@TypeOf(field)) == .optional and field == null;
        if (!is_missing) {
            try out.objectField(name);
            try one(out, field);
        }
    }
    try out.endObject();
}

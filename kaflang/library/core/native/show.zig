//! Every value as text.
const std = @import("std");
const process = @import("process.zig");
const List = @import("list.zig").List;

const there = @import("things.zig").there;

const Text = @import("text.zig").Text;
const Writer = std.Io.Writer;
/// No number has this size.
const Letter = u21;

/// Puts texts and other values one after another.
pub fn join(parts: anytype) Text {
    const scratch = process.beginText();
    inline for (parts) |part| plain(scratch, part) catch @panic("there is no memory left");
    return process.endText();
}

pub fn written(letters: anytype) Text {
    if (@TypeOf(letters) == Letter) return join(.{letters});

    const scratch = process.beginText();
    if (@TypeOf(letters) == List(u8))
        scratch.writeAll(letters.items) catch @panic("there is no memory left")
    else for (letters.items) |letter| plain(scratch, letter) catch @panic("there is no memory left");
    return process.endText();
}

/// A text is only its letters.
pub fn plain(out: *Writer, value: anytype) Writer.Error!void {
    switch (@TypeOf(value)) {
        Text => try out.writeAll(value.slice()),
        Letter => {
            var bytes: [4]u8 = undefined;
            const length = std.unicode.wtf8Encode(value, &bytes) catch return out.writeAll("\u{fffd}");
            try out.writeAll(bytes[0..length]);
        },
        else => |Value| if (@typeInfo(Value) == .optional) {
            if (there(value)) |inside| try plain(out, inside) else try out.writeAll("null");
        } else try show(out, value),
    }
}

/// As it could be written in code: a text inside something else has its signs around it.
pub fn show(out: *Writer, value: anytype) Writer.Error!void {
    const Value = @TypeOf(value);
    if (Value == Text) return out.print("\"{s}\"", .{value.slice()});
    if (Value == Letter) {
        try out.writeByte('\'');
        try plain(out, value);
        return out.writeByte('\'');
    }

    switch (@typeInfo(Value)) {
        .int, .float => try out.print("{d}", .{value}),
        .bool => try out.print("{}", .{value}),
        .optional => if (there(value)) |inside| try show(out, inside) else try out.writeAll("null"),
        .array => try showItems(out, &value),
        .vector => |vector| {
            const parts: [vector.len]vector.child = value;
            try out.writeByte('(');
            try showSeveral(out, &parts);
            try out.writeByte(')');
        },
        .@"enum" => try out.writeAll(@tagName(value)),
        .@"union" => switch (value) {
            inline else => |inside, tag| {
                try out.writeAll(@tagName(tag));
                if (@TypeOf(inside) != void) try showFields(out, inside);
            },
        },
        .@"struct" => |info| {
            if (@hasDecl(Value, "is_list")) return showItems(out, value.items);
            if (@hasDecl(Value, "is_deep")) return show(out, value.seen().*);
            if (@hasDecl(Value, "is_map") or @hasDecl(Value, "is_each_case")) return showEntries(out, value);
            if (@hasDecl(Value, "is_range")) return showRange(out, value);
            if (@hasDecl(Value, "is_thing")) return out.print("{s} {d}", .{ value.name(), value.number() });
            if (@hasDecl(Value, "is_interface")) return value.table.show(value.hidden.value.?, out);
            if (@hasDecl(Value, "kaf_name")) try out.writeAll(Value.kaf_name);
            if (info.is_tuple) try showParts(out, value) else try showFields(out, value);
        },
        else => @compileError("this cannot be shown"),
    }
}

fn showItems(out: *Writer, items: anytype) Writer.Error!void {
    try out.writeByte('[');
    try showSeveral(out, items);
    try out.writeByte(']');
}

fn showSeveral(out: *Writer, items: anytype) Writer.Error!void {
    for (items, 0..) |item, i| {
        if (i > 0) try out.writeAll(", ");
        try show(out, item);
    }
}

fn showEntries(out: *Writer, map: anytype) Writer.Error!void {
    if (map.keySlice().len == 0) return out.writeAll("[:]");
    try out.writeByte('[');
    for (map.keySlice(), map.valueSlice(), 0..) |key, value, i| {
        if (i > 0) try out.writeAll(", ");
        try show(out, key);
        try out.writeAll(": ");
        try show(out, value);
    }
    try out.writeByte(']');
}

fn showRange(out: *Writer, range: anytype) Writer.Error!void {
    try show(out, range.from);
    try out.writeAll(if (range.reached) "..=" else "..<");
    try show(out, range.to);
}

fn showParts(out: *Writer, tuple: anytype) Writer.Error!void {
    try out.writeByte('(');
    inline for (tuple, 0..) |part, i| {
        if (i > 0) try out.writeAll(", ");
        try show(out, part);
    }
    try out.writeByte(')');
}

fn showFields(out: *Writer, value: anytype) Writer.Error!void {
    try out.writeByte('(');
    inline for (@typeInfo(@TypeOf(value)).@"struct".field_names, 0..) |name, i| {
        if (i > 0) try out.writeAll(", ");
        try out.writeAll(name ++ ": ");
        try show(out, @field(value, name));
    }
    try out.writeByte(')');
}

/// How something is shown whose type is only known to its interface.
pub const Show = *const fn (*const anyopaque, *Writer) Writer.Error!void;

pub fn showing(comptime Value: type) Show {
    return struct {
        fn showValue(value: *const anyopaque, out: *Writer) Writer.Error!void {
            const known: *const Value = @ptrCast(@alignCast(value));
            try show(out, known.*);
        }
    }.showValue;
}

//! Which line of kaflang every line of the Zig file comes from. A comment says so wherever it changes, and the
//! list at the end is for the program itself, when it crashes.
const std = @import("std");
const Error = @import("writer.zig").Error;
const Expr = @import("../check/code.zig").Expr;
const Source = @import("../source.zig").Source;
const Writer = @import("writer.zig").Writer;

const sign = "//@ ";
const nowhere = "nowhere";

/// What comes next in the Zig file belongs to this.
pub const Line = struct { source: *const Source, number: usize };

/// Has to be called where a new line may begin.
pub fn comeTo(w: *Writer, value: *const Expr) Error!void {
    if (w.place.in_core) return;
    const at = value.at orelse return;
    try change(w, .{ .source = at.source, .number = try numberOf(w, at) });
}

/// After something inside of an expression that has lines of its own.
pub fn comeBack(w: *Writer, before: ?Line) Error!void {
    if (before) |line| try change(w, line);
}

fn change(w: *Writer, to: Line) Error!void {
    if (w.line) |line| if (line.source == to.source and line.number == to.number) return;

    w.line = to;
    try w.print("\n" ++ sign ++ "{s}:{d}\n", .{ to.source.path, to.number });
}

/// What comes next was written by nobody.
pub fn leave(w: *Writer) Error!void {
    w.line = null;
    try w.print("\n" ++ sign ++ nowhere ++ "\n", .{});
}

/// Counting from the beginning each time would take long in a large file.
fn numberOf(w: *Writer, at: Expr.At) Error!usize {
    const known = try w.line_starts.getOrPut(w.arena, at.source);
    if (!known.found_existing) {
        var starts: std.ArrayList(u32) = .empty;
        for (at.source.text, 0..) |letter, i| if (letter == '\n') try starts.append(w.arena, @intCast(i + 1));
        known.value_ptr.* = starts.items;
    }
    return std.sort.upperBound(u32, known.value_ptr.*, at.place, comesBefore) + 1;
}

fn comesBefore(place: u32, start: u32) std.math.Order {
    return std.math.order(place, start);
}

/// A file, and under it a line in Zig and the line of the file that it comes from.
pub fn list(text: []const u8, out: *std.Io.Writer) Error!void {
    try out.print("\npub const lines =\n    \\\\\n", .{});
    var file: []const u8 = "";
    var number: usize = 0;
    var all = std.mem.splitScalar(u8, text, '\n');
    while (all.next()) |line| {
        number += 1;
        if (!std.mem.startsWith(u8, line, sign)) continue;

        const colon = std.mem.lastIndexOfScalar(u8, line, ':') orelse {
            try out.print("    \\\\ {d} 0\n", .{number});
            continue;
        };
        const path = line[sign.len..colon];
        if (!std.mem.eql(u8, path, file)) try out.print("    \\\\{s}\n", .{path});
        file = path;
        try out.print("    \\\\ {d} {s}\n", .{ number, line[colon + 1 ..] });
    }
    try out.print(";\n", .{});
}

/// Such as `words.kf:12`, for a line of the Zig file.
pub fn find(text: []const u8, wanted: usize) ?[]const u8 {
    var found: ?[]const u8 = null;
    var number: usize = 0;
    var all = std.mem.splitScalar(u8, text, '\n');
    while (all.next()) |line| {
        number += 1;
        if (number > wanted) break;
        if (std.mem.startsWith(u8, line, sign)) found = line[sign.len..];
    }
    const place = found orelse return null;
    return if (std.mem.eql(u8, place, nowhere)) null else place;
}

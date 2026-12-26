//! Other programs, and what this one was given.
const std = @import("std");
const core = @import("core");
const kept = @import("native/kept.zig");
const starting = @import("native/starting.zig");
const Text = core.Text;

pub const begin = starting.begin;
pub const readLine = @import("native/reading.zig").readLine;
pub const complain = core.complain;
pub const Running = kept.Running;

pub fn end(code: i64) noreturn {
    if (code < 0 or code > 255) core.crash("a program ends with a number from 0 to 255");
    core.leave(@intCast(code));
}

/// They stay where they are until the program ends.
pub fn environment() core.Map(Text, Text) {
    var all: core.Map(Text, Text) = .{};
    for (core.environ.block.view().slice) |entry| {
        const both = std.mem.span(entry);
        const sign = std.mem.indexOfScalarPos(u8, both, @min(1, both.len), '=') orelse continue;
        all.set(.fixed(both[0..sign]), Text.fixed(both[sign + 1 ..]));
    }
    return all;
}

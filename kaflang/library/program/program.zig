//! Other programs, and what this one was given.
const std = @import("std");
const core = @import("core");
const kept = @import("native/kept.zig");
const starting = @import("native/starting.zig");
const Text = core.Text;

pub const begin = starting.begin;
pub const Running = kept.Running;

/// They stay where they are until the program ends.
pub fn environment() core.Map(Text, Text) {
    var all: core.Map(Text, Text) = .{};
    for (core.environ.block.view().slice) |entry| {
        const both = std.mem.span(entry);
        const end = std.mem.indexOfScalarPos(u8, both, @min(1, both.len), '=') orelse continue;
        all.set(.fixed(both[0..end]), Text.fixed(both[end + 1 ..]));
    }
    return all;
}

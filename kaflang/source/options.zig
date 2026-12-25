//! What may stand between the name of a command and its path.
const std = @import("std");

pub const Options = struct {
    /// Folders with further libraries.
    libraries: []const []const u8 = &.{},
    /// Where the Zig file goes.
    to: ?[]const u8 = null,
    /// Once more after every change.
    watch: bool = false,
    /// What comes after the options.
    rest: []const [:0]const u8 = &.{},

    /// Nothing when one of them is not known, or misses what it needs.
    pub fn read(arena: std.mem.Allocator, words: []const [:0]const u8) !?Options {
        var found: Options = .{};
        var libraries: std.ArrayList([]const u8) = .empty;
        var left = words;
        while (left.len > 0 and std.mem.startsWith(u8, left[0], "--")) {
            const name = left[0]["--".len..];
            left = left[1..];
            if (std.mem.eql(u8, name, "watch")) {
                found.watch = true;
                continue;
            }

            if (left.len == 0) return null;
            if (std.mem.eql(u8, name, "library")) {
                try libraries.append(arena, left[0]);
            } else if (std.mem.eql(u8, name, "to")) {
                found.to = left[0];
            } else return null;
            left = left[1..];
        }
        found.libraries = libraries.items;
        found.rest = left;
        return found;
    }
};

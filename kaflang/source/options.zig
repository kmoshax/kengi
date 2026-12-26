//! What stands behind the name of a command: options, and then paths.
const std = @import("std");
const Name = @import("command.zig").Command.Name;

pub const Options = struct {
    /// Folders with further libraries.
    libraries: []const []const u8 = &.{},
    /// Where the Zig file goes.
    to: ?[]const u8 = null,
    /// Once more after every change.
    watch: bool = false,
    /// What comes after the options, and never nothing.
    rest: []const [:0]const u8 = &.{},

    /// `wrong` says why nobody can know what is wanted.
    pub const Found = union(enum) { good: Options, wrong: []const u8 };

    pub fn read(arena: std.mem.Allocator, command: Name, words: []const [:0]const u8) !Found {
        var reading: Reading = .{ .arena = arena, .command = command, .left = words };
        const options = reading.all() catch |why| switch (why) {
            error.Wrong => return .{ .wrong = reading.wrong },
            error.OutOfMemory => return error.OutOfMemory,
        };
        return .{ .good = options };
    }
};

const Reading = struct {
    arena: std.mem.Allocator,
    command: Name,
    left: []const [:0]const u8,
    wrong: []const u8 = "",

    const Error = error{ Wrong, OutOfMemory };
    const Option = enum { @"--library", @"--to", @"--watch" };

    fn all(self: *Reading) Error!Options {
        var found: Options = .{};
        var libraries: std.ArrayList([]const u8) = .empty;
        while (self.left.len > 0 and isOption(self.left[0])) {
            const word = self.take();
            const option = std.meta.stringToEnum(Option, word) orelse return self.fail("there is no {s}", .{word});
            if (option != .@"--library" and self.command != .write) return self.fail("{s} is for kaf write", .{word});
            switch (option) {
                .@"--library" => try libraries.append(self.arena, try self.pathOf(option)),
                .@"--to" => found.to = try self.pathOf(option),
                .@"--watch" => found.watch = true,
            }
        }
        found.libraries = libraries.items;
        found.rest = self.left;
        try self.checkRest(found);
        return found;
    }

    fn checkRest(self: *Reading, found: Options) Error!void {
        const rest = found.rest;
        if (rest.len == 0) return self.fail("kaf {t} needs a file or a folder", .{self.command});
        // Everything there is for the program.
        if (self.command == .run) return;

        for (rest) |word| if (isOption(word)) return self.fail("{s} has to stand before the path", .{word});
        if (self.command == .write and found.to == null) return self.fail("kaf write needs --to and a file before the path", .{});
        const takes_several = self.command == .check or self.command == .format;
        if (rest.len > 1 and !takes_several) return self.fail("kaf {t} takes one path, and here is also {s}", .{ self.command, rest[1] });
    }

    fn take(self: *Reading) [:0]const u8 {
        defer self.left = self.left[1..];
        return self.left[0];
    }

    fn pathOf(self: *Reading, option: Option) Error![]const u8 {
        const is_missing = self.left.len == 0 or isOption(self.left[0]);
        return if (is_missing) self.fail("{t} needs a path behind it", .{option}) else self.take();
    }

    fn fail(self: *Reading, comptime why: []const u8, parts: anytype) Error {
        self.wrong = try std.fmt.allocPrint(self.arena, why, parts);
        return error.Wrong;
    }

    fn isOption(word: []const u8) bool {
        return std.mem.startsWith(u8, word, "-");
    }
};

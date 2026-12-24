//! From the beginning of a program to its end.
const std = @import("std");
const show = @import("show.zig");
const List = @import("list.zig").List;

pub var io: std.Io = undefined;
pub var memory: std.mem.Allocator = undefined;

var out_buffer: [8192]u8 = undefined;
var out: std.Io.File.Writer = undefined;
/// Somebody reads along, so nothing may wait in the buffer.
var is_watched = false;

pub fn start(init: std.process.Init) List([]const u8) {
    io = init.io;
    memory = init.arena.allocator();
    const stdout = std.Io.File.stdout();
    out = stdout.writerStreaming(io, &out_buffer);
    is_watched = stdout.isTty(io) catch false;

    const all = init.minimal.args.toSlice(memory) catch return .{};
    var given: List([]const u8) = .{};
    for (all[1..]) |argument| given.append(argument);
    return given;
}

pub fn end() void {
    out.interface.flush() catch {};
}

pub fn print(value: anytype) void {
    show.plain(&out.interface, value) catch return;
    out.interface.writeByte('\n') catch return;
    if (is_watched) end();
}

/// Why the program could not do what it should.
pub fn complain(why: []const u8) void {
    end();
    std.debug.print("{s}\n", .{why});
}

pub fn crash(why: []const u8) noreturn {
    @panic(why);
}

pub fn crashed(why: []const u8, address: ?usize) noreturn {
    end();
    std.debug.defaultPanic(why, address);
}

/// Puts a value where it stays.
pub fn keep(value: anytype) *@TypeOf(value) {
    const place = memory.create(@TypeOf(value)) catch @panic("there is no memory left");
    place.* = value;
    return place;
}

pub fn space(comptime Item: type, count: usize) []Item {
    return memory.alloc(Item, count) catch @panic("there is no memory left");
}

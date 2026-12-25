//! From the beginning of a program to its end.
const std = @import("std");
const program = @import("root");
const show = @import("show.zig");
const things = @import("things.zig");
const List = @import("list.zig").List;
const Text = @import("text.zig").Text;

pub var io: std.Io = undefined;

/// `kaf self` wants to hear about everything that is given back twice, too late or never.
pub const is_watching_memory = @hasDecl(program, "watches_memory");
var watched: std.heap.SafeAllocator = .init(std.heap.page_allocator, .{});
/// For what is kept here from the beginning of a program to its end.
pub const lasting = if (is_watching_memory) watched.allocator() else std.heap.smp_allocator;
/// For all values. A library may exchange it, and has to put it back before the end.
pub var memory = lasting;

var out_buffer: [8192]u8 = undefined;
var out: std.Io.File.Writer = undefined;
/// Somebody reads along, so nothing may wait in the buffer.
var is_read_now = false;

pub fn start(init: std.process.Init) List(Text) {
    io = init.io;
    const stdout = std.Io.File.stdout();
    out = stdout.writerStreaming(io, &out_buffer);
    is_read_now = stdout.isTty(io) catch false;

    const all = init.minimal.args.toSlice(init.arena.allocator()) catch return .{};
    var given: List(Text) = .{};
    for (all[1..]) |argument| given.append(.fixed(argument));
    return given;
}

pub fn end() void {
    flush();
    if (!is_watching_memory) return;
    things.end();
    scratch.deinit();
    const lost = watched.deinitLog(false);
    if (lost > 0) std.debug.print("{d} pieces of memory were never given back\n", .{lost});
}

pub fn flush() void {
    out.interface.flush() catch {};
}

pub fn print(value: anytype) void {
    show.plain(&out.interface, value) catch return;
    out.interface.writeByte('\n') catch return;
    if (is_read_now) flush();
}

/// Why the program could not do what it should.
pub fn complain(why: Text) void {
    flush();
    std.debug.print("{s}\n", .{why.slice()});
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

/// How long a text becomes is only known when it is finished, so it is first written here.
var scratch: std.Io.Writer.Allocating = .init(lasting);

pub fn beginText() *std.Io.Writer {
    scratch.clearRetainingCapacity();
    return &scratch.writer;
}

pub fn endText() Text {
    return Text.part(scratch.written()).copied();
}

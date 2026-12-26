//! From the beginning of a program to its end.
const std = @import("std");
const program = @import("root");
const show = @import("show.zig");
const moments = @import("moments.zig");
const outside = @import("outside.zig");
const things = @import("things.zig");
const tiny = @import("tiny.zig");
const turns = @import("turns.zig");
const List = @import("list.zig").List;
const Text = @import("text.zig").Text;

pub var io: std.Io = undefined;
/// The names and values that this program was started with.
pub var environ: std.process.Environ = undefined;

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

/// Zig would bring its own, and with it an allocator that keeps stack traces: more code than most programs have.
var threaded: std.Io.Threaded = undefined;

pub fn start(init: std.process.Init.Minimal) List(Text) {
    tiny.countAsNothing();
    threaded = .init(lasting, .{ .argv0 = .init(init.args), .environ = init.environ });
    io = threaded.io();
    environ = init.environ;
    const stdout = std.Io.File.stdout();
    out = stdout.writerStreaming(io, &out_buffer);
    is_read_now = stdout.isTty(io) catch false;

    // They are there until the program ends, so nobody watches whether they are given back.
    const all = init.args.toSlice(std.heap.smp_allocator) catch return .{};
    var given: List(Text) = .{};
    for (all[1..]) |argument| given.append(.fixed(argument));
    return given;
}

/// How often something was copied that has memory of its own. The compiler avoids that, and whoever watches sees whether it does.
var copy_count: usize = 0;

pub fn noteCopy() void {
    if (is_watching_memory) copy_count += 1;
}

/// What a library has to do before the program is gone, also when it is broken. Another library would need a list of them.
pub var before_end: ?*const fn () void = null;

pub fn end() void {
    flush();
    if (before_end) |do| do();
    if (!is_watching_memory) return;
    if (turns.is_slow) outside.end();
    turns.end();
    things.end();
    moments.end();
    threaded.deinit();
    scratch.deinit();
    if (copy_count > 0) std.debug.print("copies of values with memory: {d}\n", .{copy_count});
    const lost = watched.deinitLog(false);
    if (lost > 0) std.debug.print("{d} pieces of memory were never given back\n", .{lost});
}

/// From wherever it is.
pub fn leave(code: u8) noreturn {
    flush();
    if (before_end) |do| do();
    std.process.exit(code);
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
    const place = bytes(count * @sizeOf(Item), .of(Item));
    return @as([*]Item, @ptrCast(@alignCast(place)))[0..count];
}

/// Moves them when there is no room behind them.
pub fn more(comptime Item: type, items: []Item, count: usize) []Item {
    const place = moreBytes(@ptrCast(items), count * @sizeOf(Item), .of(Item));
    return @as([*]Item, @ptrCast(@alignCast(place)))[0..count];
}

pub fn giveBack(comptime Item: type, items: []const Item) void {
    giveBytesBack(@ptrCast(@constCast(items)), .of(Item));
}

// The rest is the same for all types, so that Zig makes it only once.

pub fn bytes(count: usize, alignment: std.mem.Alignment) [*]u8 {
    if (count == 0) return @ptrFromInt(alignment.toByteUnits());
    return memory.rawAlloc(count, alignment, @returnAddress()) orelse @panic("there is no memory left");
}

fn moreBytes(old: []u8, count: usize, alignment: std.mem.Alignment) [*]u8 {
    if (old.len > 0) {
        if (memory.rawRemap(old, alignment, count, @returnAddress())) |place| return place;
    }
    const larger = bytes(count, alignment);
    @memcpy(larger[0..old.len], old);
    giveBytesBack(old, alignment);
    return larger;
}

pub fn giveBytesBack(old: []u8, alignment: std.mem.Alignment) void {
    if (old.len == 0) return;
    // Whoever still looks at it should notice.
    if (is_watching_memory) @memset(old, 0x55);
    memory.rawFree(old, alignment, @returnAddress());
}

/// How long a text becomes is only known when it is finished, so it is first written here. Every thread has its own.
threadlocal var scratch: std.Io.Writer.Allocating = .init(lasting);

pub fn beginText() *std.Io.Writer {
    scratch.clearRetainingCapacity();
    return &scratch.writer;
}

pub fn endText() Text {
    return Text.of(written());
}

/// Until the next text begins.
pub fn written() []const u8 {
    return scratch.written();
}

/// Before a thread does something else, or nothing any more.
pub fn giveScratchBack() void {
    scratch.deinit();
    scratch = .init(lasting);
}

//! A match without a picture, on a computer that needs neither a screen nor a graphics card. Players find it by its port.
const std = @import("std");
const net = @import("network");
const server = @import("server");
const words = @import("words");
const Memory = @import("memory").Memory;
const linux = std.os.linux;

const wrong = 1;
const mistake = 2;

/// True once somebody wants it to end.
var has_to_end: std.atomic.Value(bool) = .init(false);

pub fn main(init: std.process.Init) !u8 {
    var memory: Memory = .{};
    const result = try run(init, memory.allocator());
    return if (memory.end()) result else wrong;
}

fn run(init: std.process.Init, gpa: std.mem.Allocator) !u8 {
    const starter = linux.getppid();
    endWhenAsked();

    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    var plan: server.Plan = .{};
    words.read(.{&plan}, arguments[1..]) catch {
        std.debug.print("{s}", .{server.help});
        return mistake;
    };
    const saved = server.Saved.find(arena, init.io, &plan) catch return mistake;
    try say(init.io, .level, "{s}", .{plan.map});

    var match: server.Match = undefined;
    match.start(gpa, .{ .io = init.io }, plan) catch |reason| {
        std.log.err("the match does not start: {t}", .{reason});
        return mistake;
    };
    defer match.end();
    if (saved) |before| try before.begin(&match.server);
    try say(init.io, .port, "{d}", .{match.server.wire.ownPort()});

    while (!has_to_end.load(.acquire)) {
        const is_alone = plan.owned and linux.getppid() != starter;
        if (is_alone) break;
        try match.goOn();
    }
    return 0;
}

fn say(io: std.Io, what: net.Said, comptime format: []const u8, about: anytype) !void {
    var line: [1024]u8 = undefined;
    const text = try std.fmt.bufPrint(&line, "{s}" ++ format ++ "\n", .{what.beginning()} ++ about);
    try std.Io.File.stdout().writeStreamingAll(io, text);
}

/// The match is saved before the program ends, so it may not be killed in the middle of a tick.
fn endWhenAsked() void {
    const action: std.posix.Sigaction = .{ .handler = .{ .handler = endSoon }, .mask = std.posix.sigemptyset(), .flags = 0 };
    for ([_]std.posix.SIG{ .INT, .TERM, .HUP }) |signal| std.posix.sigaction(signal, &action, null);
}

fn endSoon(_: std.posix.SIG) callconv(.c) void {
    has_to_end.store(true, .release);
}

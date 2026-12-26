//! A match in a window. The server of it is another program, on this computer or on another one.
const std = @import("std");
const client = @import("client");
const net = @import("network");
const words = @import("words");
const Memory = @import("memory").Memory;
const First = @import("window.zig").First;
const Rehearsal = @import("rehearsal.zig").Rehearsal;
const play = @import("window.zig").play;

const wrong = 1;
const mistake = 2;

const help =
    \\kengi <address> <options>      joins a match on another computer
    \\kengi <options>                starts one on this computer and joins it
    \\
    \\  --server <program> <options>       comes last: what starts a server here. All that follows is for the server
    \\  --title                            begins with the menu of the game instead of a match, if it has one
    \\  --port <n>                         of the match on another computer
    \\  --rehearse <second:deed,...>       does this and nothing else: a key, a place to point at, a picture or the end, such as
    \\                                     8:enter,9:-0.7x0.2,10:/tmp/a.png,11:end
    \\
++ client.help;

pub fn main(init: std.process.Init) !u8 {
    var memory: Memory = .{};
    const result = try run(init, memory.allocator());
    if (memory.end()) return result;

    std.debug.print("SOMETHING IS WRONG: memory was not given back at the end\n", .{});
    return wrong;
}

fn run(init: std.process.Init, gpa: std.mem.Allocator) !u8 {
    const began = net.realNow(init.io);
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const wanted = Wanted.read(arguments[1..]) catch {
        std.debug.print("{s}", .{help});
        return mistake;
    };

    var options = wanted.options;
    const home = try options.readHome(arena, init.io);
    var files: client.Files = try .init(arena, gpa, init.io, &options, .pictures);
    defer files.free();
    try play(gpa, init.io, &options, &files, wanted.first, wanted.command, wanted.rehearsal, home, began);
    return 0;
}

const Wanted = struct {
    options: client.Options = .{},
    first: First,
    /// The words that start a server.
    command: []const []const u8,
    rehearsal: Rehearsal,

    const Beginning = struct { port: u16 = net.default_port, title: bool = false, rehearse: Rehearsal = .{} };

    fn read(arguments: []const [:0]const u8) !Wanted {
        const end = for (arguments, 0..) |word, number| {
            if (std.mem.eql(u8, word, "--server")) break number;
        } else arguments.len;
        const has_address = end > 0 and words.nameIn(arguments[0]) == null;

        var options: client.Options = .{};
        var beginning: Beginning = .{};
        try words.read(.{ &options, &beginning }, arguments[@intFromBool(has_address)..end]);
        const command = arguments[@min(end + 1, arguments.len)..];
        if (!has_address and command.len == 0) return error.UnknownOption;
        return .{
            .options = options,
            .first = if (has_address) .{ .elsewhere = try .parse(arguments[0], beginning.port) } else if (beginning.title) .asked else .usual,
            .command = command,
            .rehearsal = beginning.rehearse,
        };
    }
};

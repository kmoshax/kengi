//! A match in a window. The server of it is another program, on this computer or on another one.
const std = @import("std");
const client = @import("client");
const net = @import("network");
const words = @import("words");
const Memory = @import("memory").Memory;
const play = @import("window.zig").play;

const wrong = 1;
const mistake = 2;

const help =
    \\kengi <address> <options>      joins a match on another computer
    \\kengi <options> --server <program> <its options>
    \\                               starts a server on this computer and joins it. All that follows is for the server
    \\
    \\  --port <n>                         of a match on another computer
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
    switch (wanted.place) {
        .elsewhere => |server| try play(gpa, init.io, &options, &files, .{ .server = server }, home, began),
        .here => |command| {
            var neighbour: client.Neighbour = try .start(init.io, command);
            defer neighbour.end();
            options.map = try neighbour.level();
            try play(gpa, init.io, &options, &files, .{ .neighbour = &neighbour }, home, began);
        },
    }
    return 0;
}

const Wanted = struct {
    options: client.Options,
    place: union(enum) {
        elsewhere: net.Address,
        /// The words that start a server.
        here: []const []const u8,
    },

    /// Where a match on another computer is.
    const Port = struct { port: u16 = net.default_port };

    fn read(arguments: []const [:0]const u8) !Wanted {
        var options: client.Options = .{};
        for (arguments, 0..) |word, number| if (std.mem.eql(u8, word, "--server")) {
            const command = arguments[number + 1 ..];
            if (command.len == 0) return error.UnknownOption;
            try words.read(.{&options}, arguments[0..number]);
            return .{ .options = options, .place = .{ .here = command } };
        };

        if (arguments.len == 0) return error.UnknownOption;
        var place: Port = .{};
        try words.read(.{ &options, &place }, arguments[1..]);
        return .{ .options = options, .place = .{ .elsewhere = try .parse(arguments[0], place.port) } };
    }
};

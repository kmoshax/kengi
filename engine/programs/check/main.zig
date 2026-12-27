//! A match that plays by itself, with the server and two players in one program, whose time only passes from picture to picture.
const std = @import("std");
const client = @import("client");
const net = @import("network");
const server = @import("server");
const words = @import("words");
const Memory = @import("memory").Memory;
const Moment = @import("moment.zig").Moment;
const Trial = @import("trial.zig").Trial;
const help = @import("trial.zig").help;
const report = @import("report.zig");

const wrong = 1;
const mistake = 2;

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
    var options: client.Options = .{};
    // Nobody else may come.
    var plan: server.Plan = .{ .owned = true };
    var trial: Trial = .{};
    read(&options, &plan, &trial, arguments[1..]) catch {
        std.debug.print("{s}\nfor the player:\n{s}\nfor the match:\n{s}", .{ help, client.help, server.help });
        return mistake;
    };

    if (trial.problems.len > 0) try std.Io.Dir.cwd().createDirPath(init.io, trial.problems);
    const moment = readMoment(arena, init.io, trial.again) catch return mistake;
    if (moment) |then| then.prepare(&options, &plan, &trial);
    const home = try options.readHome(arena, init.io);
    var files: client.Files = try .init(arena, gpa, init.io, &options, if (trial.blind) .no_pictures else .pictures);
    defer files.free();
    return report.run(gpa, init.io, .{ .options = &options, .plan = plan, .trial = &trial, .moment = moment }, &files, home, began);
}

fn read(options: *client.Options, plan: *server.Plan, trial: *Trial, arguments: []const [:0]const u8) !void {
    try words.read(.{ options, plan, trial }, arguments);
    if (trial.blind and trial.wantsPictures()) return error.UnknownOption;
}

fn readMoment(arena: std.mem.Allocator, io: std.Io, path: []const u8) !?Moment {
    if (path.len == 0) return null;
    return Moment.read(arena, io, path) catch |reason| {
        const why = switch (reason) {
            error.MadeForAnotherEngine => "it was kept by an engine that wrote moments in another way. The check that made it makes a new one",
            else => @errorName(reason),
        };
        std.log.err("cannot play {s} again: {s}", .{ path, why });
        return reason;
    };
}

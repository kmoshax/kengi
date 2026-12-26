//! Plays every map in a folder, each with several numbers of players, many matches at once, and puts together what was wrong in all of them.
const std = @import("std");
const Disk = @import("disk.zig").Disk;
const Programs = @import("programs.zig").Programs;
const Wishes = @import("wishes.zig").Wishes;

/// The card draws no more than this at once without holding everybody up.
const most_drawn = 4;
/// A fault that is seen less often than this, in percent, is not worth a line.
const seldom = 0.3;
const patience: std.Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(10 * 60), .clock = .awake } };

const Match = struct {
    name: []const u8,
    map: []const u8,
    bots: []const u8,
    is_fine: bool = false,
    said: []const u8 = "",
};

pub fn tour(disk: Disk, programs: Programs, own: []const []const u8, wanted: Wishes) !u8 {
    var options: std.ArrayList([]const u8) = .empty;
    try options.appendSlice(disk.arena, wanted.given);
    const maps = take(&options, "--maps") orelse {
        std.debug.print("a tour needs --maps and a folder with maps\n", .{});
        return 1;
    };
    const bots = take(&options, "--bots") orelse "12";
    const game = wanted.games[0];

    const release: []const []const u8 = if (wanted.has(.release)) &.{"--release"} else &.{};
    const build = try std.mem.concat(disk.arena, []const u8, &.{ own, &.{ "build", game }, release });
    if (try programs.need(build) != 0) return 1;

    var trip: Trip = .{
        .disk = disk,
        .programs = programs,
        .check = try std.mem.concat(disk.arena, []const u8, &.{ own, &.{ "check", game, "--built" }, options.items }),
        .folder = try disk.path("{s}/.made/tour", .{game}),
        .matches = try matchesOf(disk, maps, bots),
    };
    try disk.empty(trip.folder);
    try trip.playAll(if (has(options.items, "--blind")) try std.Thread.getCpuCount() / 2 else most_drawn);
    return trip.report();
}

/// Everything that is not about the tour goes on to `check`.
fn take(options: *std.ArrayList([]const u8), name: []const u8) ?[]const u8 {
    for (options.items, 0..) |option, i| if (std.mem.eql(u8, option, name) and i + 1 < options.items.len) {
        _ = options.orderedRemove(i);
        return options.orderedRemove(i);
    };
    return null;
}

fn has(options: []const []const u8, name: []const u8) bool {
    for (options) |option| if (std.mem.eql(u8, option, name)) return true;
    return false;
}

fn matchesOf(disk: Disk, maps: []const u8, bots: []const u8) ![]Match {
    var matches: std.ArrayList(Match) = .empty;
    for (try disk.list(maps, ".kengi")) |file| {
        var counts = std.mem.splitScalar(u8, bots, ',');
        while (counts.next()) |count| try matches.append(disk.arena, .{
            .name = try disk.path("{s}-{s}", .{ std.fs.path.stem(file), count }),
            .map = try disk.path("{s}/{s}", .{ maps, file }),
            .bots = count,
        });
    }
    return matches.items;
}

const Trip = struct {
    disk: Disk,
    programs: Programs,
    check: []const []const u8,
    folder: []const u8,
    matches: []Match,
    next: std.atomic.Value(usize) = .init(0),

    fn playAll(self: *Trip, at_once: usize) !void {
        var players: std.Io.Group = .init;
        for (0..at_once) |_| try players.concurrent(self.disk.io, playOneAfterAnother, .{self});
        try players.await(self.disk.io);
    }

    fn playOneAfterAnother(self: *Trip) std.Io.Cancelable!void {
        while (true) {
            const number = self.next.fetchAdd(1, .monotonic);
            if (number >= self.matches.len) return;
            const match = &self.matches[number];
            self.play(match, number) catch |why| std.debug.panic("cannot play {s}: {t}", .{ match.name, why });
            std.debug.print("{s}  {s}\n", .{ if (match.is_fine) "fine " else "WRONG", match.name });
        }
    }

    fn play(self: *Trip, match: *Match, number: usize) !void {
        const place = try self.disk.path("{s}/{s}", .{ self.folder, match.name });
        try self.disk.empty(place);
        const with = [_][]const u8{ "--map", match.map, "--bots", match.bots, "--port", try self.programs.port(number), "--problems", place };
        const said = try self.programs.listen(try std.mem.concat(self.disk.arena, []const u8, &.{ self.check, &with }), patience);
        match.is_fine = said.code == 0;
        match.said = said.text;
        try self.disk.write(try self.disk.path("{s}/said.txt", .{place}), said.text);
    }

    fn report(self: *const Trip) !u8 {
        var faults: std.ArrayList(Fault) = .empty;
        for (self.matches) |*match| {
            var lines = std.mem.splitScalar(u8, match.said, '\n');
            while (lines.next()) |line| if (Fault.read(line, match.name)) |fault| try faults.append(self.disk.arena, fault);
        }
        try reportFaults(self.disk.arena, faults.items);

        var wrong: usize = 0;
        for (self.matches) |match| {
            if (!match.is_fine) wrong += 1;
        }
        std.debug.print("\n{d} of {d} matches are fine. What they said, and photographs, are in {s}\n", .{ self.matches.len - wrong, self.matches.len, self.folder });
        if (wrong == 0) return 0;

        std.debug.print("wrong:", .{});
        for (self.matches) |match| if (!match.is_fine) std.debug.print(" {s}", .{match.name});
        std.debug.print("\n", .{});
        return 1;
    }
};

/// Each kind once, with the match in which it was seen most often.
fn reportFaults(arena: std.mem.Allocator, faults: []Fault) !void {
    std.mem.sortUnstable(Fault, faults, {}, Fault.isMoreOften);
    var shown: std.StringHashMapUnmanaged(void) = .empty;
    for (faults) |fault| {
        if (fault.often < seldom) break;
        if ((try shown.getOrPut(arena, fault.what)).found_existing) continue;

        var others: usize = 0;
        for (faults) |other| {
            if (std.mem.eql(u8, other.what, fault.what)) others += 1;
        }
        std.debug.print("{d:>6.2} %  {s}: {s}, worst {s}, and in {d} others\n", .{ fault.often, fault.what, fault.match, fault.worst, others - 1 });
    }
}

const Fault = struct {
    what: []const u8,
    /// In percent of all looks.
    often: f32,
    /// How bad, when and where.
    worst: []const u8,
    match: []const u8,

    /// `a foot jumps: 0.20 % of 900 looks, worst 1.01 where 0.10 is fine, after 2.25 s, number 7 at 1 2 3`
    fn read(line: []const u8, match: []const u8) ?Fault {
        const what, const rest = std.mem.cutScalar(u8, line, ':') orelse return null;
        const often, const looks = std.mem.cut(u8, std.mem.trimStart(u8, rest, " "), " % of ") orelse return null;
        _, const worst = std.mem.cut(u8, looks, " looks, worst ") orelse return null;
        return .{ .what = what, .often = std.fmt.parseFloat(f32, often) catch return null, .worst = worst, .match = match };
    }

    fn isMoreOften(_: void, a: Fault, b: Fault) bool {
        return a.often > b.often;
    }
};

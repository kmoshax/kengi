//! `kengi check`: plays by itself without a window, takes pictures, and reports what is wrong.
const std = @import("std");
const net = @import("network");
const draw = @import("renderer");
const units = @import("sound").units;
const Shared = @import("bridge").Shared;
const client = @import("client");
const Match = @import("server").Match;
const About = @import("moment.zig").About;
const Session = @import("session.zig").Session;
const Wanted = @import("session.zig").Wanted;
const Visit = @import("visit.zig");
const fileOf = @import("evidence.zig").fileOf;
const profile = @import("profile.zig");
const twin = @import("twin.zig");
const seconds = client.seconds;

/// In metres each second. Whoever plays by itself presses every key of the game, also those that make it slow, and may be in a small room.
const slowest_walk = 0.5;
/// How often the server may put a player somewhere else, in percent. Whoever touches others or falls cannot know better.
const most_corrections = 3;
/// What looks wrong this seldom is reported, but the check still passes. In percent.
const rare = 1;
/// Unless it is so many times as bad as what is fine. Then once is enough.
const unforgivable = 5;
/// How long the GPU may take for one picture, in milliseconds, so that there are 60 in a second.
const longest_picture = 1000.0 / 60.0;

/// Ends with 1 when something is wrong.
pub fn run(gpa: std.mem.Allocator, io: std.Io, wanted: Wanted, files: *client.Files, home: ?client.Home, began: i96) !u8 {
    const trial = wanted.trial;
    var session: Session = undefined;
    try session.start(gpa, io, wanted, files, began);
    defer session.end();
    if (trial.profile) for ([_]*Shared{ session.match.host.shared, session.players[0].host.shared }) |shared| {
        shared.samples.are_wanted = true;
    };
    try session.play();

    if (home) |folder| {
        var kept = folder;
        try kept.keep(&session.players[0].host.shared.settings);
    }
    if (session.past) |past| try past.save(io, trial.problems);
    if (session.renderer) |*renderer| {
        if (trial.problems.len > 0) try session.evidence.save(io, trial.problems, renderer.targets.width, renderer.targets.height);
    }
    session.recorder.examine(&session.watch);
    const saved = if (canBeSaved(&wanted)) try compareSaved(gpa, &session.match, trial.problems) else null;
    const visits = trial.server.len > 0 and wanted.moment == null;
    const visit: ?Visit = if (visits) .make(gpa, io, wanted.options, trial.server) else null;
    if (trial.heard.len > 0) try session.recorder.save(trial.heard);

    var text: [16384]u8 = undefined;
    var blame: [2048]u8 = undefined;
    var report: Report = .{ .out = .fixed(&text), .session = &session, .blame = .fixed(&blame), .can_be_saved = canBeSaved(&wanted), .saved = saved, .visit = visit };
    try report.write();
    std.debug.print("{s}", .{report.out.buffered()});
    return @intFromBool(report.blame.end > 0);
}

/// What is played again has begun in the middle.
fn canBeSaved(wanted: *const Wanted) bool {
    return wanted.trial.problems.len > 0 and wanted.moment == null;
}

fn compareSaved(gpa: std.mem.Allocator, match: *Match, folder: []const u8) !?twin.Difference {
    const path = try std.fmt.allocPrint(gpa, "{s}/saved.kengi", .{folder});
    defer gpa.free(path);
    return twin.compare(gpa, match, path);
}

const Report = struct {
    out: std.Io.Writer,
    session: *Session,
    /// Why something is wrong, one reason after the other. Nothing when all is fine.
    blame: std.Io.Writer,
    can_be_saved: bool,
    /// Where the match went another way after it was saved and read again.
    saved: ?twin.Difference,
    /// Nothing when it was not asked for.
    visit: ?Visit,

    fn write(self: *Report) !void {
        try self.session.beginning.write(&self.out);
        for (&self.session.players, self.session.walked, 0..) |*player, walked, i| try self.writePlayer(player, walked, i);
        try self.writeServer();
        if (self.session.renderer) |*renderer| {
            try self.writeDrawing(renderer);
            try self.writeMemory(&renderer.gpu.account);
        } else try self.out.writeAll("drawing: nothing was drawn, so NOBODY LOOKED AT PICTURES. Bodies and things were looked at.\n");
        try self.writeSound();
        if (self.session.match.host.shared.ledger.change_count > 0) {
            for (&self.session.players, 0..) |*player, i| try self.compareChanges(player.host.shared, i);
        }
        for (self.session.watch.notes()) |*note| try self.out.print("{s}: {s}\n", .{ note.about, note.read() });
        if (self.can_be_saved and self.saved == null) {
            try self.out.print("saved and read again: a second program plays the next {d} ticks the same way\n", .{twin.ticks});
        }
        if (self.saved) |*difference| {
            try self.accuse(true, "a match that was saved does not go on as it was", .{});
            try self.out.writeAll("saved and read again: ");
            try difference.write(&self.out);
            try self.out.writeAll("\n");
        }
        if (self.visit) |*visit| try self.writeVisit(visit);
        if (self.session.trial.profile) try self.writeProfiles();
        try self.writeFaults();
        if (self.session.moment) |moment| try self.compareWith(moment.about);
        if (self.blame.end == 0) return self.out.writeAll("all fine\n");
        try self.out.print("SOMETHING IS WRONG: {s}\n", .{self.blame.buffered()});
    }

    fn accuse(self: *Report, is_wrong: bool, comptime reason: []const u8, parts: anytype) !void {
        if (!is_wrong) return;
        if (self.blame.end > 0) try self.blame.writeAll(", ");
        try self.blame.print(reason, parts);
    }

    fn writePlayer(self: *Report, player: *const client.Player, walked: f32, number: usize) !void {
        const joined = &player.client;
        const crashes = player.host.crashes;
        const snapshots_behind = (self.session.match.server.tick_count -| joined.newest) / net.every;
        const missed = self.session.match.server.players[joined.slot].missed;
        const corrected = joined.prediction_error.share();
        const stands = number == 0 and self.session.trial.stand != null;
        const walks = stands or self.session.moment != null or walked > slowest_walk * self.session.trial.seconds;
        try self.accuse(joined.state != .playing, "player {d} is not in the match", .{number});
        try self.accuse(snapshots_behind >= 30, "player {d} hears nothing from the server", .{number});
        try self.accuse(!walks, "the eye of player {d} hardly moves, whatever its hands do", .{number});
        try self.accuse(crashes > 0, "the game of player {d} crashed", .{number});
        try self.accuse(corrected > most_corrections, "player {d} is somewhere else than the server says", .{number});

        try self.out.print("player {d}: {t}, walked {d:.0} m, {d} snapshots behind, ", .{ number, joined.state, walked, snapshots_behind });
        try self.out.print("corrected in {d:.1} % of all answers, by {d:.3} m at worst, {d} inputs missed, {d:.1} % of what it was told lost, {d} crashes\n", .{
            corrected, joined.prediction_error.worst, missed, self.session.match.server.told[joined.slot].shareLost(), crashes,
        });
    }

    fn writeServer(self: *Report) !void {
        const server = &self.session.match.server;
        const host = &self.session.match.host;
        try self.accuse(host.crashes > 0, "the game of the server crashed", .{});
        try self.accuse(host.shared.dropped > 0, "there are more entities than the game has places for", .{});

        const kilobytes = @as(f32, @floatFromInt(server.wire.sent)) / 1000;
        const player_count: f32 = @floatFromInt(self.session.players.len);
        try self.out.print("server: {d} players, tick {d:.3} ms average, {d:.3} ms worst, {d:.0} kB/s to each player, ", .{
            server.count(),
            seconds(self.session.match.all_ticks) * 1000 / atLeastOne(self.session.match.tick_count -| net.rate),
            seconds(self.session.match.slowest_tick) * 1000,
            kilobytes / self.session.time() / player_count,
        });
        try self.out.print("{d} entities found no place, {d} crashes, {d} code changes, ", .{ host.shared.dropped, host.crashes, host.reloads });
        try self.out.print("match {x:0>16} of {d} ticks\n", .{ self.session.sum, self.session.match.tick_count });
    }

    fn writeDrawing(self: *Report, renderer: *const draw.Renderer) !void {
        try self.out.print("drawing: {s}, {d}x{d} drawn at {d}x{d}\n", .{
            std.mem.sliceTo(&renderer.gpu.name, 0), renderer.targets.width, renderer.targets.height, renderer.drawn[0], renderer.drawn[1],
        });
        for (self.session.times[0..self.session.look_count], 1..) |*measured, number| {
            const times = &measured.average;
            // A weak GPU draws fewer pixels until it is fast enough, which is not known yet in a short match.
            const is_slow = renderer.gpu.strong and times.total > longest_picture;
            try self.accuse(is_slow, "the GPU takes {d:.1} ms for a picture", .{times.total});

            try self.out.print("  GPU {d:.2} ms average", .{times.total});
            if (self.session.look_count > 1) try self.out.print(" from place {d}", .{number});
            try self.out.writeAll(", of it");
            for (std.enums.values(draw.Part)) |part| try self.out.print("  {t} {d:.2}", .{ part, times.parts.get(part) });
            try self.out.print(". CPU {d:.2} ms, shown {d:.1} ms after the hands were read\n", .{ times.cpu, times.age });

            try self.out.print("  GPU {d:.2} ms in the quickest quarter, of it", .{measured.quickest.total});
            for (std.enums.values(draw.Part)) |part| try self.out.print("  {t} {d:.2}", .{ part, measured.quickest.parts.get(part) });
            try self.out.writeAll("\n");
        }
    }

    fn writeSound(self: *Report) !void {
        const recorder = &self.session.recorder;
        const hearing = recorder.hearing;
        const mixer = &hearing.mixer;
        const sounds = &hearing.shared.sounds;
        if (sounds.recipe_count == 0) return;

        const heard: f32 = units.seconds(recorder.heard.items.len);
        try self.out.print("sound: {d} began, {d} found no voice, {d:.1} ways to the ear on average and {d} at most, ", .{
            hearing.stage.begun, hearing.stage.lost, @as(f32, @floatFromInt(mixer.all_ways)) / atLeastOne(mixer.blocks), mixer.most,
        });
        try self.out.print("{d:.2} % of a thread to mix and {d:.2} % to look around, loudest {d:.1} dB, ", .{
            seconds(hearing.mixing) * 100 / heard, seconds(hearing.looking) * 100 / heard, units.decibels(recorder.loudest()),
        });
        try self.out.print("{d} sounds of {d:.1} MB made in {d:.2} s, {d} recordings are missing\n", .{
            sounds.recipe_count, @as(f32, @floatFromInt(hearing.shelf.bytes())) / 1e6, hearing.made_in, hearing.shelf.missing,
        });
    }

    /// Megabytes on the GPU, for everybody who took some.
    fn writeMemory(self: *Report, account: anytype) !void {
        try self.out.print("memory: {d:.0} MB on the GPU,", .{megabytes(account.total() - account.beside_the_card)});
        for (account.all()) |entry| {
            if (entry.bytes > 0) try self.out.print(" {s} {d:.0}", .{ entry.who, megabytes(entry.bytes) });
        }
        if (account.beside_the_card > 0) try self.out.print(", and {d:.0} MB of it FOUND NO PLACE THERE", .{megabytes(account.beside_the_card)});
        try self.out.writeAll("\n");
    }

    fn writeVisit(self: *Report, visit: *const Visit) !void {
        if (visit.reason) |reason| return self.accuse(true, "nobody can join the server that people play with: {t}", .{reason});
        try self.out.print("the server that people play with: somebody saw its world after {d:.2} s\n", .{visit.joined_after.?});
    }

    fn writeProfiles(self: *Report) !void {
        const session = self.session;
        const program = session.options.game;
        try profile.write(session.gpa, session.io, &self.out, "the server", program, &session.match.host.shared.samples);
        try profile.write(session.gpa, session.io, &self.out, "player 0", program, &session.players[0].host.shared.samples);
    }

    /// What a player has is always the beginning of what the server has.
    fn compareChanges(self: *Report, shared: *const Shared, number: usize) !void {
        const ledger = &shared.ledger;
        const server = &self.session.match.host.shared.ledger;
        const all = std.mem.sliceAsBytes(server.changes[0..server.change_count]);
        const have = std.mem.sliceAsBytes(ledger.changes[0..ledger.change_count]);
        const same = std.mem.startsWith(u8, all, have) and ledger.change_count + 200 > server.change_count;
        try self.accuse(!same, "player {d} has other changes than the server", .{number});

        try self.out.print("ledger of player {d}: {d} of {d} changes, {s}\n", .{
            number,
            ledger.change_count,
            server.change_count,
            if (same) "the same as the server" else "DIFFERENT from the server",
        });
    }

    /// What was seen in the pictures of the first player.
    fn writeFaults(self: *Report) !void {
        for (self.session.watch.faults()) |fault| {
            if (fault.times == 0) continue;
            const share = @as(f32, @floatFromInt(fault.times)) * 100 / atLeastOne(fault.looks);
            const is_wrong = self.session.moment == null and (share > rare or fault.worst > fault.limit * unforgivable);
            try self.accuse(is_wrong, "{s}", .{fault.what});
            try self.out.print("{s}: {d:.2} % of {d} looks, worst {d:.3} where {d:.3} is fine, after {d:.2} s, number {d} at {d:.1} {d:.1} {d:.1}\n", .{
                fault.what, share, fault.looks, fault.worst, fault.limit, fault.second, fault.who, fault.at[0], fault.at[1], fault.at[2],
            });
        }

        const past = self.session.past orelse return;
        const kept = past.kept.items.len;
        if (kept == 0) return;
        var name: [512]u8 = undefined;
        const newest = try fileOf(&name, self.session.trial.problems, past.kept.items[kept - 1].what, "kengi");
        try self.out.print("{d} of them can be played again, such as with --again {s}\n", .{ kept, newest });
    }

    /// Whether the fault of a moment that was played again is gone.
    fn compareWith(self: *Report, then: *const About) !void {
        const now = for (self.session.watch.faults()) |fault| {
            if (std.mem.eql(u8, fault.what, then.name())) break fault.worst;
        } else 0;
        try self.accuse(now > then.limit, "{s} again", .{then.name()});
        try self.out.print("played again: {s}, {d:.3} then and {d:.3} now, where {d:.3} is fine", .{ then.name(), then.worst, now, then.limit });
        const goes_as_then = self.session.goes_as_then orelse false;
        const may_be_missed = now <= then.limit and !goes_as_then;
        try self.out.writeAll(if (may_be_missed) ", but people went other ways than then, so it may only not have come up\n" else "\n");
    }
};

fn megabytes(bytes: u64) f32 {
    return @as(f32, @floatFromInt(bytes)) / (1 << 20);
}

/// To divide by.
fn atLeastOne(count: anytype) f32 {
    return @floatFromInt(@max(1, count));
}

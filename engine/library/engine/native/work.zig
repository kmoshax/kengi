//! Who is doing something at this moment, and what they see.
const std = @import("std");
const core = @import("core");
const Shared = @import("bridge").Shared;
const At = @import("things.zig").At;
const worlds = @import("world.zig");
const World = worlds.World;

pub var shared: *Shared = undefined;
/// The world as it is.
pub var now: *World = undefined;
/// The same when the last tick began.
pub var before: *World = undefined;

pub const Work = struct {
    who: At = .{ .thing = 0, .slot = 0, .life = 0 },
    /// Where it finds itself, and where it sees everybody else. These are not the same for somebody whose picture is a little
    /// older than the world: what they aimed at is where they saw it.
    own: *World,
    others: *World,
    clock: f64 = 0,
    /// On the computer of a player, who only guesses what the server will decide. Nothing happens to others then.
    is_guess: bool = false,
    is_drawing: bool = false,
    /// Who waits for the answer.
    asker: ?*const Work = null,
};

pub var current: Work = undefined;

/// What somebody does, from beginning to end. Nothing happens where nobody handles it.
pub fn do(next: Work, handler: anytype, given: anytype) Answer(@TypeOf(handler)) {
    const known = if (@typeInfo(@TypeOf(handler)) == .optional) handler orelse return else handler;
    const interrupted = current;
    current = next;
    defer current = interrupted;
    return @call(.auto, known, .{next.who} ++ given);
}

/// Stays until somebody else has answered.
pub fn ask(who: At, handler: anytype, given: anytype) Answer(@TypeOf(handler)) {
    const asker = current;
    var next = asker;
    next.who = who;
    next.others = asker.own;
    next.asker = &asker;
    return do(next, handler, given);
}

pub fn Answer(comptime Handler: type) type {
    const Known = if (@typeInfo(Handler) == .optional) std.meta.Child(Handler) else Handler;
    return @typeInfo(std.meta.Child(Known)).@"fn".return_type.?;
}

/// It is in the middle of something, and may be waiting for others.
pub fn isBusy(at: At) bool {
    var next: ?*const Work = &current;
    while (next) |work| : (next = work.asker) if (work.who.is(at)) return true;
    return false;
}

pub inline fn worldOf(at: At) *World {
    return if (at.is(current.who)) current.own else current.others;
}

pub fn wantedRules() core.Text {
    return .part(shared.rules.name());
}

pub fn luck() i64 {
    return shared.luck;
}

/// Only the server decides that.
pub fn goToNextLevel() void {
    if (!current.is_guess) shared.leaves_level = 1;
}

pub fn isGuess() bool {
    return current.is_guess;
}

pub fn clock() f64 {
    return current.clock;
}

pub fn isLocal(at: At) bool {
    const local = if (current.is_drawing) shared.through else shared.me;
    return current.is_guess and worlds.is_played[at.thing] and at.slot == local;
}

/// Whether we know more of it than the server has said.
pub fn isOwn(at: At) bool {
    return worlds.is_played[at.thing] and at.slot == shared.me;
}

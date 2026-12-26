//! Multiplayer over UDP. The server runs the real world. Each player's computer sends only keys and aim, runs its
//! own player ahead without waiting, and corrects itself when the server's answer differs.
//!
//! The engine does not know what is in the world. To it every entity is a row of numbers (`bridge/rows.zig`), and a player is told which of
//! them have changed since they last knew how that row was. Each packet can be read without any other. When one is lost, only what was in
//! it is told again, as it is by then.
const std = @import("std");

pub const Wire = @import("wire.zig").Wire;
pub const Press = @import("script.zig").Press;
pub const Script = @import("script.zig").Script;
pub const Seat = @import("script.zig").Seat;
pub const Clock = @import("wire.zig").Clock;
pub const Address = @import("wire.zig").Address;
pub const packet = @import("packet.zig");
pub const realNow = @import("wire.zig").realNow;

/// What a server says on its own lines while it starts, for the program or the person that has started it. The level comes long before
/// anybody can join, so that whoever wants to can already read it too.
pub const Said = enum {
    level,
    port,

    pub fn beginning(self: Said) []const u8 {
        return switch (self) {
            .level => "the level is ",
            .port => "waiting for players on port ",
        };
    }
};

/// Computers can only play together when their games send the same things and start from the same bytes.
pub fn versionOf(shared: *const @import("bridge").Shared) u64 {
    return shared.layout ^ shared.ledger.hash;
}

/// Another one for each match and each build of the game, so that nothing from another one is taken for the world.
pub fn stampOf(shared: *const @import("bridge").Shared, token: u32) u32 {
    return @as(u32, @truncate(shared.layout)) ^ token;
}

/// Longer than every answer to it.
pub const hello_size = 300;

pub const default_port = 27960;
/// Ticks in a second, and seconds in a tick.
pub const rate = 60;
pub const step: f32 = 1.0 / @as(f32, rate);
/// Seconds since the match began.
pub fn clockAt(tick: u32) f64 {
    return @as(f64, @floatFromInt(tick)) / rate;
}
pub const every = @import("bridge").rows.every;
/// Others are drawn this many ticks in the past, so that nobody sees it when one message is lost.
pub const behind = 6;
/// So many changes of the ledger are on their way to a player at most, before the first of them has arrived.
pub const changes_ahead = 64 * packet.changes_in_one;
/// How many inputs of a player the server remembers.
pub const kept = 64;
/// How many of the last inputs go into each packet, so one lost packet changes nothing.
pub const resend = 10;

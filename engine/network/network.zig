//! Multiplayer over UDP. The server runs the real world. Each player's computer sends only keys and aim, runs its
//! own player ahead without waiting, and corrects itself when the server's answer differs.
//!
//! The engine never looks inside the world: a snapshot is a row of bytes made by the game, and only the bytes
//! that changed since the last snapshot a player confirmed are sent.
const std = @import("std");

pub const Server = @import("server.zig").Server;
pub const Client = @import("client.zig").Client;
pub const Wire = @import("wire.zig").Wire;
pub const Host = @import("host").Host;
pub const bots = @import("bots.zig");
pub const Press = @import("script.zig").Press;
pub const Script = @import("script.zig").Script;
pub const Seat = @import("script.zig").Seat;
pub const Clock = @import("wire.zig").Clock;
pub const realNow = @import("wire.zig").realNow;

/// Computers can only play together when their games send the same things and start from the same bytes.
pub fn versionOf(shared: *const @import("bridge").Shared) u64 {
    return shared.layout ^ shared.ledger.hash;
}

/// Longer than every answer to it.
pub const hello_size = 300;

pub const Address = @import("wire.zig").Address;
pub const default_port = 27960;
/// Ticks in a second, and seconds in a tick.
pub const rate = 60;
pub const step: f32 = 1.0 / @as(f32, rate);
/// Seconds since the match began.
pub fn clockAt(tick: u32) f64 {
    return @as(f64, @floatFromInt(tick)) / rate;
}
/// Ticks between snapshots.
pub const every = 2;
/// Others are drawn this many ticks in the past, so that one lost snapshot goes unnoticed.
pub const behind = 6;
/// So many changes of the ledger are on their way to a player at most, before the first of them has arrived.
pub const changes_ahead = 64 * @import("server.zig").changes_in_packet;
/// How many snapshots and inputs are remembered.
pub const kept = 64;
/// How many of the last inputs go into each packet, so one lost packet changes nothing.
pub const resend = 10;

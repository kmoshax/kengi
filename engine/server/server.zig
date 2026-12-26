//! The side that decides: a match, everybody who is in it, and what they are told. Nothing here draws or sounds, and no program that only
//! shows a match can use this package.
pub const Match = @import("match.zig").Match;
pub const Plan = @import("plan").Plan;
pub const Saved = @import("saved.zig").Saved;
pub const Saver = @import("saved.zig").Saver;
pub const Server = @import("connections.zig").Server;
pub const bots = @import("bots.zig");
pub const help = @import("plan").help;
pub const worldIn = @import("saved.zig").worldIn;

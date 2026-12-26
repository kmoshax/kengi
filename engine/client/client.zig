//! The side that shows a match to one player: a connection, a copy of the game that runs a little ahead, and everything that is read, drawn
//! and heard. It knows nothing of how a server decides, which is another package.
pub const Beginning = @import("start.zig").Beginning;
pub const Block = @import("hearing.zig").Block;
pub const Files = @import("files.zig").Files;
pub const Hearing = @import("hearing.zig").Hearing;
pub const Home = @import("home.zig").Home;
pub const Neighbour = @import("neighbour.zig").Neighbour;
pub const Options = @import("options.zig").Options;
pub const Player = @import("player.zig").Player;
pub const Start = @import("start.zig").Start;
pub const help = @import("options.zig").help;
pub const seconds = @import("time.zig").seconds;
pub const startRenderer = @import("picture.zig").startRenderer;

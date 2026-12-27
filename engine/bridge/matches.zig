//! How a menu of the game says which match it wants, and what the engine tells it. At the beginning all of it is zero.
const File = @import("bridge.zig").File;

pub const max_levels = 256;

pub const Matches = extern struct {
    wish: Wish = .{},
    state: State = .none,
    /// The game has something to show while there is no match, because it has asked whether there is one.
    is_asked: bool = false,
    /// All levels on this computer, sorted by name.
    level_count: u32 = 0,
    levels: [max_levels]File = @splat(.{}),

    pub fn known(self: *const Matches) []const File {
        return self.levels[0..@min(self.level_count, max_levels)];
    }
};

pub const Wish = extern struct {
    /// Goes up with each one, and is 0 before the first.
    edition: u32 = 0,
    where: enum(u32) { here, elsewhere } = .here,
    /// The name of the level for one of our own, and the address of any other.
    name: File = .{},
    bots: u32 = 0,
    /// What the match is about, in a word that the game knows.
    rules: File = .{},
    /// Whether we take no part in it.
    only_looks: bool = false,
    /// Whether people on other computers can come.
    is_open: bool = false,
};

pub const State = enum(u32) { none, coming, here, lost };

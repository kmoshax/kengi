//! A world of blocks without an end, seen up to the horizon. Every block is one metre, and the floor of the world is at y 0.
//!
//! 1. A game says what every column holds. The land is made of that in parts of 32 by 32 columns (`parts.zig`), only where somebody
//!    walks or looks. A server without a window has only the parts that people touch, and those around them.
//! 2. A part of level 0 has whole blocks. In each further level a column is twice as wide, so each level reaches twice as far as the one
//!    before and costs the same. The last one ends beyond any horizon. A wide column is asked for at four places. It is as high as at
//!    least half of them, and shows the mean of their colours, also on its sides, so that a slope is no stairs (`making.zig`).
//! 3. The game program makes parts on a few threads and puts them into the `Store`. What physics misses is made at once.
//! 4. The engine wishes for the parts that it wants to draw, the most urgent first, and takes them out of the store. It keeps only
//!    what the GPU needs of them: faces to draw, and columns for rays, which so hit exactly what is drawn (`rays.slang`).
//! 5. A part stays until everything that takes its place is there (`choice.zig`), and then one dissolves into the other.
//! 6. The sides of a part go down to the floor of the world at its edge, so there is no crack beside a part of another level.
//! 7. What was built and dug is in the ledger, in order. Every part knows how many of these changes it has. One that lacks some is
//!    made again, near or far. So changes are seen from everywhere, by whoever joins later, after a crash and by new code.
const std = @import("std");

pub const layout = @import("layout.zig");
pub const Kind = layout.Kind;
pub const Cells = @import("cells.zig").Cells;
pub const Changed = @import("changes.zig").Changed;
pub const Key = @import("parts.zig").Key;
pub const Packer = @import("parts.zig").Packer;
pub const Part = @import("parts.zig").Part;
pub const Run = @import("parts.zig").Run;
pub const Spot = @import("changes.zig").Spot;
pub const Tops = @import("parts.zig").Tops;
pub const Store = @import("store.zig").Store;
pub const highest = @import("parts.zig").highest;
pub const kindAt = @import("parts.zig").kindAt;
pub const levels = @import("parts.zig").levels;
pub const stored_parts = @import("store.zig").places;
pub const wide = @import("parts.zig").wide;
pub const with_edge = @import("parts.zig").with_edge;
pub const writeRuns = @import("parts.zig").write;

/// As many as a byte can name, so no byte is a wrong kind.
pub const max_kinds = 256;

/// So many parts can be made at the same time, and a few more are ready to be next.
pub const max_wishes = 64;

/// A part with at least so many of the changes in the ledger.
pub const Wish = extern struct { key: Key, changes: u32 = 0, unused: u32 = 0 };

/// What a game and the engine tell each other about the world, in the memory that they share.
pub const Share = extern struct {
    /// In blocks. Zero when there is no such world.
    height: u32,
    /// Goes up when all the land may be another.
    version: u32,
    kinds: [max_kinds]Kind,
    /// From the engine, the most urgent first.
    wishes: [max_wishes]Wish,
    wish_count: u32,
    store: Store,

    /// The world stays from one picture to the next.
    pub fn clear(_: *Share) void {}

    pub fn walls(self: *Share) Cells {
        return .{ .height = @intCast(self.height), .share = self, .kinds = &self.kinds };
    }

    pub fn wish(self: *Share, wanted: Wish) void {
        if (self.wish_count == max_wishes) return;
        for (self.wishes[0..self.wish_count]) |known| if (known.key == wanted.key) return;
        self.wishes[self.wish_count] = wanted;
        self.wish_count += 1;
    }
};

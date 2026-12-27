//! What a game says about sounds, in the memory that it shares with the engine.
const std = @import("std");

pub const max_sounds = 256;
pub const max_layers = 10;
/// Things that are said in one picture.
pub const max_said = 1024;

/// Sounds are laid over each other. What the numbers mean for each kind is told by the game's library.
pub const Layer = extern struct {
    kind: Kind,
    /// In decibels, against the other layers.
    louder: f32 = 0,
    /// Seconds.
    after: f32 = 0,
    rises: f32 = 0,
    fades: f32 = 0,
    /// Times in a second.
    low: f32 = 0,
    high: f32 = 0,
    count: u32 = 0,
    /// Of a recording, with zeros after it.
    name: [32]u8 = @splat(0),

    pub const Kind = enum(u32) { blast, crack, ring, hiss, grains, beats, recording };
};

/// How a sound is made. Its place in the list is its number.
pub const Recipe = extern struct {
    /// In decibels, 1 m away, over an eighth of a second.
    loudness: f32 = 0,
    /// It has no end, and is heard for as long as it is said.
    is_steady: bool = false,
    layer_count: u32 = 0,
    /// The other layers are only for when there is no recording.
    is_replaced: bool = false,
    layers: [max_layers]Layer = @splat(.{ .kind = .hiss }),
};

/// Something that is heard while this picture is seen.
pub const Said = extern struct {
    sound: u32,
    /// Different for everybody who says something, and the same from one picture to the next.
    painter: u32,
    where: Where,
    /// In decibels, against what the recipe says.
    louder: f32 = 0,
    /// How fast what is steady goes on, and so how high it sounds: from 0.7 to 1.3.
    faster: f32 = 1,
    /// Where it is, or where it begins to fly in a straight line. In metres, and metres each second.
    from: [3]f32 = @splat(0),
    to: [3]f32 = @splat(0),
    speed: f32 = 0,
    /// Seconds since it began, and when that was in the match. Both are 0 for what is steady.
    age: f32 = 0,
    began: f64 = 0,

    pub const Where = enum(u32) { place, way, head };
};

pub const Share = extern struct {
    /// Goes up when a game program has written down its recipes.
    edition: u32,
    recipe_count: u32,
    recipes: [max_sounds]Recipe,
    said_count: u32,
    said: [max_said]Said,

    /// Before the game says what is in the next picture.
    pub fn clear(self: *Share) void {
        self.said_count = 0;
    }

    pub fn say(self: *Share, what: Said) void {
        if (self.said_count == self.said.len) return;
        self.said[self.said_count] = what;
        self.said_count += 1;
    }

    pub fn allRecipes(self: *const Share) []const Recipe {
        return self.recipes[0..@min(self.recipe_count, max_sounds)];
    }

    pub fn allSaid(self: *const Share) []const Said {
        return self.said[0..@min(self.said_count, max_said)];
    }
};

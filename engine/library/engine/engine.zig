//! What the engine's library does in Zig.
const drawing = @import("native/drawing.zig");
const things = @import("native/things.zig");
const walls = @import("native/walls.zig");
const work = @import("native/work.zig");

pub const main = @import("native/match.zig").main;

pub const At = things.At;
pub const Thing = things.Thing;
pub const Any = things.Any;

pub const clock = work.clock;
pub const isDown = @import("native/keys.zig").isDown;

pub const slide = walls.slide;
pub const distanceToWall = walls.distanceToWall;
pub const distanceToBox = walls.distanceToBox;
pub const placeOnMap = walls.placeOnMap;
pub const noise = walls.noise;

pub const camera = drawing.camera;
pub const box = drawing.box;
pub const panel = drawing.panel;
pub const glow = drawing.glow;
pub const smoke = drawing.smoke;
pub const light = drawing.light;
pub const leaveMark = @import("native/marks.zig").leaveMark;
pub const sky = drawing.sky;
pub const ground = drawing.ground;

/// For other libraries. One that puts something into the world has a `PartOfWorld`, as `blocks` does.
pub const canvas = drawing.canvas;
pub const shared = &work.shared;
pub const isGuess = work.isGuess;

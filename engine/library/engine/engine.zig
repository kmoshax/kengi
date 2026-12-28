//! What the engine's library does in Zig.
const around = @import("native/around.zig");
const drawing = @import("native/drawing.zig");
const keys = @import("native/keys.zig");
const marked = @import("native/marked.zig");
const things = @import("native/things.zig");
const walls = @import("native/walls.zig");
const work = @import("native/work.zig");
const worlds = @import("native/world.zig");

pub const main = @import("native/match.zig").main;

pub const At = things.At;
pub const Thing = things.Thing;
pub const Any = things.Any;

pub const clock = work.clock;
pub const wantedRules = work.wantedRules;
pub const luck = work.luck;
pub const goToNextLevel = work.goToNextLevel;
pub const Keys = keys.Keys;
pub const Input = keys.Input;
pub const noKeys = keys.noKeys;
pub const isDown = keys.isDown;
pub const down = keys.down;
pub const wordOn = keys.wordOn;
pub const Words = keys.Words;
pub const noWords = keys.noWords;
pub const worded = keys.worded;
pub const meant = keys.meant;

pub const nearTo = around.nearTo;
pub const mayBeOnWay = around.mayBeOnWay;

pub const slide = walls.slide;
pub const hasRoom = walls.hasRoom;
pub const distanceToWall = walls.distanceToWall;
pub const wallOnWay = walls.wallOnWay;
pub const distanceToBox = walls.distanceToBox;
pub const noise = walls.noise;

pub const countOnMap = marked.countOnMap;
pub const placesNear = marked.placesNear;
pub const markedOnMap = marked.markedOnMap;
pub const looseNamed = marked.looseNamed;
pub const regionAround = marked.regionAround;

pub const seeFrom = drawing.seeFrom;
pub const mouse = drawing.mouse;
pub const box = drawing.box;
pub const glow = drawing.glow;
pub const flame = drawing.flame;
pub const smoke = drawing.smoke;
pub const light = drawing.light;
pub const sky = drawing.sky;
pub const ground = drawing.ground;
pub const film = drawing.film;
pub const drawShape = @import("native/shapes.zig").drawShape;
pub const drawStill = @import("native/shapes.zig").drawStill;

/// For other libraries. One that puts something into the world has a `PartOfWorld`, which walls.zig describes.
pub const keyOf = keys.keyOf;
pub const given = keys.given;
pub const canvas = drawing.canvas;
pub const materialOf = @import("native/materials.zig").materialOf;
pub const sheetOf = @import("native/materials.zig").sheetOf;
pub const scanOf = @import("native/materials.zig").scanOf;
pub const brightnessOf = @import("native/materials.zig").brightnessOf;
pub const shared = &work.shared;
/// Whatever has a fraction is rounded where others get it.
pub const asSent = @import("native/written.zig").asSent;
pub const Change = @import("bridge").Change;
pub const max_players = @import("bridge").max_players;
pub const isGuess = work.isGuess;
pub const current = &work.current;
pub const now = &work.now;
pub const World = worlds.World;
pub const entities = worlds.things;
pub const boundsOf = things.boundsOf;
pub const changed = walls.changed;
pub const Walk = walls.Walk;
pub const Fluid = walls.Fluid;
pub const fluidAt = walls.fluidAt;
pub const flatSide = walls.flatSide;
pub const withoutEntities = walls.withoutEntities;
pub const movedByOthers = walls.movedByOthers;
pub const heaviesBetween = walls.heaviesBetween;
pub const jolt = walls.jolt;
pub const speedBelow = walls.speedBelow;
pub const anglesOf = @import("native/blend.zig").anglesOf;

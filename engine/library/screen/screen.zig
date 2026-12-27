//! What the library `screen` does in Zig.
const flats = @import("native/flats.zig");
const overlays = @import("native/overlays.zig");
const text = @import("native/text.zig");

pub const At = overlays.At;
pub const Thing = overlays.Thing;
pub const Any = overlays.Any;

pub const halfWidth = flats.halfWidth;
pub const pixel = flats.pixel;
pub const loaded = flats.loaded;
pub const level = flats.level;
pub const hands = overlays.hands;
pub const wentDown = overlays.wentDown;
pub const takeHands = overlays.takeHands;
pub const takeKey = overlays.takeKey;
pub const turnHands = overlays.turnHands;
pub const say = overlays.say;
pub const lens = flats.lens;
pub const lightOnReliefs = flats.lightOnReliefs;
pub const putBox = flats.putBox;
pub const putArc = flats.putArc;
pub const putShape = flats.putShape;
pub const putPicture = flats.putPicture;
pub const putBand = flats.putBand;
pub const putLamp = flats.putLamp;
pub const putText = text.putText;
pub const widthOf = text.widthOf;

/// What the engine's library asks.
pub const PartOfWorld = struct {
    pub fn begin(_: bool) void {}
    pub const show = overlays.show;
};

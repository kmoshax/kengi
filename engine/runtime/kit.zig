//! What compiled game code can use. The game compiler emits calls to these.
const math = @import("math");
const physics = @import("physics");
const entities = @import("entities.zig");
/// All of it is for play.zig, which sets it up.
pub const blocks = @import("blocks.zig");

pub const V2 = math.V2;
pub const V3 = math.V3;
pub const dot = math.dot;
pub const length = math.length;
pub const normalize = math.normalize;
pub const cross = math.cross;
pub const clamp = math.clamp;
pub const approach = math.approach;
pub const aim = math.aim;

pub const Input = @import("input").Input;
pub const Button = @import("input").Button;
pub const Id = entities.Id;
pub const Pool = entities.Pool;
pub const Queue = entities.Queue;

pub const Block = physics.Block;
pub const Moved = physics.Moved;
pub const slide = physics.slide;
pub const rayBox = physics.rayBox;
pub const rayLevel = physics.rayLevel;

pub const Kind = @import("shaders").Kind;
pub const BlockHit = blocks.BlockHit;
pub const blockAt = blocks.blockAt;
pub const rayBlock = blocks.rayBlock;
pub const layer = blocks.layer;
pub const noise = math.noise;

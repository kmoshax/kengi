//! What compiled game code can use. The game compiler emits calls to these.
const shared = @import("shared");
const math = shared.math;
const entities = @import("entities.zig");
/// The whole of these is for play.zig, which sets them up.
pub const collide = @import("collide.zig");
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

pub const Input = shared.memory.Input;
pub const Id = entities.Id;
pub const Pool = entities.Pool;
pub const Queue = entities.Queue;

pub const Block = collide.Block;
pub const Moved = collide.Moved;
pub const slide = collide.slide;
pub const rayBox = collide.rayBox;
pub const rayLevel = collide.rayLevel;

pub const Kind = shared.gpu.Kind;
pub const BlockHit = blocks.BlockHit;
pub const blockAt = blocks.blockAt;
pub const rayBlock = blocks.rayBlock;
pub const layer = blocks.layer;
pub const noise = blocks.noise;

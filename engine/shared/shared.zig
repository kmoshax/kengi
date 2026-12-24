//! What the engine and the game program both know. This folder uses nothing outside itself.
pub const math = @import("math.zig");
pub const gpu = @import("gpu.zig");
pub const pack = @import("pack.zig");
pub const memory = @import("memory.zig");

pub const V2 = math.V2;
pub const V3 = math.V3;
pub const Shared = memory.Shared;
pub const Cells = @import("cells.zig").Cells;

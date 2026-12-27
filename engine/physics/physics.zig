//! Moves boxes and sends rays through a world. What the world is made of is not known here. It is a struct, and each of its
//! fields answers two questions:
//!
//! - `near(low, high, *Near)`: what of you is between these two corners?
//! - `distance(from, direction, reach) ?f32`: how far away does this ray hit you?
pub const Near = @import("near.zig").Near;
pub const Moved = @import("slide.zig").Moved;
pub const slide = @import("slide.zig").slide;
pub const hasRoom = @import("slide.zig").hasRoom;
pub const ray = @import("rays.zig").ray;
pub const hit = @import("rays.zig").hit;
pub const Hit = @import("rays.zig").Hit;
pub const rayBox = @import("rays.zig").rayBox;
pub const rayShape = @import("rays.zig").rayShape;

/// It stands upright and is not turned.
pub const Box = struct { center: [3]f32, size: [3]f32, stuff: Stuff = .unknown };

/// Everything up to `far` along `normal` is behind it.
pub const Plane = extern struct { normal: [3]f32, far: f32 };

/// A solid shape without dents: everything behind all of its planes. `low` and `high` are the corners of the box around it.
pub const Shape = struct { low: [3]f32, high: [3]f32, planes: []const Plane, stuff: Stuff = .unknown };

/// What something is made of, for whoever wants to know how it sounds and what flies off it.
pub const Stuff = enum(u32) { unknown = 0, stone, wood, metal, earth, sand, snow, grass, leaves, cloth, glass, water, _ };

pub const TurnedBox = @import("turned.zig").TurnedBox;
pub const TurnedBoxes = @import("turned.zig").TurnedBoxes;

pub const Crowd = @import("crowd.zig").Crowd;
pub const Member = @import("crowd.zig").Member;

/// What moves and can be pushed, as others see it, and what drives.
pub const Heavy = @import("heavy.zig").Heavy;
pub const Heavies = @import("heavy.zig").Heavies;
pub const Make = @import("make.zig").Make;
pub const vehicle = @import("vehicle.zig");

pub const Bodies = @import("bodies.zig").Bodies;
pub const BodyId = @import("bodies.zig").BodyId;
pub const Body = @import("body.zig").Body;
pub const Fluid = @import("fluid.zig").Fluid;
pub const Form = @import("form.zig").Form;
pub const Hold = @import("joints.zig").Hold;

//! What the renderer and the pieces of the world share. The renderer asks each piece, in this order:
//!
//!   isUsed    whether there is any of it in this match
//!   refresh   to make the pipelines it draws with, or make them again
//!   prepare   what its shaders read, and how it changes the light. The address it gives is `frame.pieces[place]`
//!   compute   what its shaders work out before anything is drawn
//!   draw      itself, once for each `Stage`
//!   free
//!
//! Something solid never lights itself. Its pixels say what is there, `Told` in shaders/seen.slang, and light comes later, once for each
//! pixel of the picture. What has a light of its own that nobody else knows, such as skin, is drawn with `shines` and gives it finished.
//! Neither adds the haze in front of it. Something clear is drawn afterwards, and lights itself with all of that.
//!
//! A piece with `looks_behind` finds everything solid in the pictures `behind` and `depth` while it draws what is clear.
//!
//! Whether a piece `stops_rays` is said in its layout.zig, and where a ray hits it by `trace<Name>` in its rays.slang.
const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const Shared = @import("bridge").Shared;
const Watch = @import("watch").Watch;

pub const Computing = @import("pipelines.zig").Computing;
pub const Drawing = @import("pipelines.zig").Drawing;
pub const Pipelines = @import("pipelines.zig").Pipelines;
pub const Progress = @import("pipelines.zig").Progress;
pub const Workshop = @import("pipelines.zig").Workshop;
pub const depth_format = @import("pipelines.zig").depth_format;
pub const hdr_format = @import("pipelines.zig").hdr_format;
pub const screen_format = @import("pipelines.zig").screen_format;
pub const screen_drawn_format = @import("pipelines.zig").screen_drawn_format;
pub const Ball = @import("balls").Ball;
pub const solid_formats = @import("pipelines.zig").solid_formats;
pub const Bindings = @import("bindings.zig").Bindings;
pub const turns = @import("bindings.zig").turns;
pub const Painting = @import("picture.zig").Painting;
pub const Picture = @import("picture.zig").Picture;
pub const Grid = @import("grid.zig").Grid;
pub const max_probes = @import("grid.zig").max_probes;
pub const Lamps = @import("lamps.zig").Lamps;
pub const Plan = @import("plan.zig").Plan;
pub const Room = @import("room.zig").Room;
pub const Things = @import("things.zig").Things;
pub const View = @import("views").View;

/// What is drawn at one moment: what throws a shadow, what does that right before the eye, what hides everything behind it, the things of that which the picture before had
/// hidden, what lies on all of them like paint, and what lets everything shine through.
pub const Stage = enum { shadow, shadow_in_front, solid, late, stain, clear };

/// One picture while it is prepared.
pub const Shot = struct {
    gpa: std.mem.Allocator,
    gpu: *vk.Gpu,
    shared: *Shared,
    /// The number of this picture.
    count: u64,
    /// Seconds since the last one.
    dt: f32,
    /// Memory for as long as this picture is drawn.
    room: *Room,
    /// Takes the pictures that a piece brings along.
    bindings: *Bindings,
    /// What is known about each scanned material, by its place in `Frame.scans`.
    scans: []const shaders.Scan = &.{},
    /// A piece may change what it does to the light.
    frame: *shaders.Frame,
    things: *Things,
    lamps: *Lamps,
    /// How light is measured. Nothing until somebody wants it in a certain way.
    plan: *?Plan,
    /// Whom a piece tells what looks wrong. Nothing when nobody asked.
    watch: ?*Watch,

    /// Says how a piece wants light to be measured. If several want something, the finest grid wins, whoever comes first.
    pub fn measure(self: *const Shot, plan: Plan) void {
        const is_finest = if (self.plan.*) |known| plan.grid.spacing < known.grid.spacing else true;
        if (is_finest) self.plan.* = plan;
    }
};

/// One picture while it is drawn.
pub const Canvas = struct {
    commands: vk.c.VkCommandBuffer,
    bindings: *const Bindings,
    frame: *const shaders.Frame,
    /// Where the GPU has it.
    frame_at: shaders.At(shaders.Frame),
    things: *const Things,
    /// 0 is the picture, and from 1 on it counts the shadow maps.
    view: u32 = 0,
    /// Things are drawn that were chosen after everything else was there.
    is_late: bool = false,

    /// Tells the shaders about the thing that is drawn next.
    pub fn say(self: *const Canvas, thing: u32, numbers: [2]u32) void {
        self.bindings.push(self.commands, .{ .frame = self.frame_at, .thing = thing, .numbers = numbers, .view = self.view });
    }

    /// Draws those that this view sees. `say` tells their shaders which view that is.
    pub fn draw(self: *const Canvas, things: Things.Range) void {
        if (things.count == 0) return;
        const choice: usize = if (self.is_late) shaders.views else self.view;
        self.things.draw(self.commands, choice, things);
    }

    /// The same view, when everything solid is there but what it had hidden before.
    pub fn late(self: Canvas) Canvas {
        var other = self;
        other.is_late = true;
        return other;
    }

    /// The same for another view.
    pub fn of(self: Canvas, view: u32) Canvas {
        var other = self;
        other.view = view;
        return other;
    }

    /// Decides what is drawn now.
    pub fn sight(self: *const Canvas) View {
        return .{ .frame = self.frame, .number = self.view };
    }
};

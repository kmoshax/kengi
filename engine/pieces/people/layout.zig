//! What the shaders of people read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

/// They throw shadows through the shadow map, and light passes through them.
pub const stops_rays = false;

/// One character in one picture.
pub const Cast = extern struct {
    vertices: At(gpu.Vertex),
    toons: At(Toon),
    parts: At(Part),
    joints: At(Bone),
    /// Where they were in the last picture.
    joints_before: At(Bone),
    soft: At(Soft),
    /// Nowhere when nobody can see so well.
    wet: At(Wet),
    soft_first: u32,
    soft_count: u32,
    /// The points from `own_first` on are where this person has them, and no longer among `vertices`.
    own: At(gpu.Vertex),
    own_first: u32,
    /// The first of its own pictures.
    picture: u32,
    /// How far the mouth is open, from 0 to 1.
    mouth: f32 = 0,
    /// The size of the pupils, as a share of what is coloured around them.
    pupil: f32 = 0.35,
    /// How many times as wide as in the file each hair is, because it stands for others that are left out.
    hair_width: f32 = 1,
    /// 1 for arms that somebody sees as their own.
    is_in_front: u32 = 0,
    /// Where the scans of this character begin among those of everything.
    first_scan: u32 = 0,
    features: Features = .{},
};

/// Triangles that share a material. Their points count joints from `first_joint` on. The number of an instance says whose they are,
/// and with its last `part_bits` bits which.
pub const Part = extern struct { first_joint: u32, toon: u32 };
pub const part_bits = 16;

/// What one person has and another one has not. Each number is from 0 to 1.
pub const Features = extern struct {
    /// From the palest skin to the darkest.
    tone: f32 = 0.2,
    freckles: f32 = 0,
    /// How much blood shows in cheeks, nose, ears and lips.
    blush: f32 = 0.6,
    /// From dry skin to skin that shines.
    oil: f32 = 0.5,
    iris: [3]f32 = .{ 0.075, 0.095, 0.11 },
    unused0: f32 = 0,
    hair: [3]f32 = .{ 0.075, 0.04, 0.022 },
    /// From just shaved to a dark stubble.
    beard: f32 = 0,
    /// How deep the skin is folded where age folds it.
    age: f32 = 0,
    dirt: f32 = 0,
    unused1: [2]f32 = .{ 0, 0 },
};

/// Three rows: from the resting body to the world.
pub const Bone = extern struct { x: [4]f32, y: [4]f32, z: [4]f32 };

/// How far an expression moves one point.
pub const Soft = extern struct { position: [3]f32, unused0: f32 = 0, normal: [3]f32, unused1: f32 = 0 };

/// One corner of a triangle of an eye. It is wet and round, however flat the eye is drawn.
pub const Wet = extern struct {
    normal: [3]f32,
    /// Its number among the vertices.
    point: u32,
    /// From the middle of the eye, to the side and up, with 1 at the edge.
    place: [2]f32,
    first_joint: u32,
    material: u32,
};

/// A material as MToon 1.0 describes it. Each `_map` is the number of a picture, or -1.
pub const Toon = extern struct {
    base: [4]f32,
    shade: [3]f32,
    shift: f32,
    emissive: [3]f32,
    toony: f32,
    rim: [3]f32,
    rim_power: f32,
    matcap: [3]f32,
    rim_lift: f32,
    outline: [3]f32,
    outline_width: f32,
    rim_mix: f32,
    outline_mix: f32,
    even: f32,
    cutoff: f32,
    scroll: [3]f32,
    bump: f32,
    uv: [4]f32,
    base_map: i32,
    shade_map: i32,
    normal_map: i32,
    emissive_map: i32,
    matcap_map: i32,
    rim_map: i32,
    shift_map: i32,
    width_map: i32,
    scroll_map: i32,
    /// Only skin has one. It lies where `uv` says, and the right hand on it lies mirrored.
    hands_map: i32,
    shift_scale: f32,
    mode: Mode,
    queue: i32,
    /// What cloth is made of. A scan is counted among those that this character names.
    stuff: gpu.Material,

    /// What it is made of. With `none` it is drawn the way its file says, and otherwise like the real thing.
    pub const Tissue = enum(u4) { none, skin, gums, teeth, eye, tears, lids, hair, cloth };

    pub const Mode = packed struct(u32) {
        see: enum(u2) { solid, cut_out, clear, _ },
        both_sides: bool,
        writes_depth: bool,
        tissue: Tissue,
        /// 0 for none, 1 as wide as the world says, 2 as wide as the screen says.
        line: u24,
    };

    pub fn clear(self: Toon) bool {
        return self.mode.see == .clear or switch (self.mode.tissue) {
            .tears, .lids, .hair => true,
            else => false,
        };
    }

    pub fn outlined(self: Toon) bool {
        return self.mode.line != 0 and self.outline_width > 0 and !self.clear();
    }
};

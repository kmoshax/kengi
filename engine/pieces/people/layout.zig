//! What the shaders of people read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

/// One character in one picture.
pub const Cast = extern struct {
    vertices: At(gpu.Vertex),
    toons: At(Toon),
    joints: At(Bone),
    soft: At(Soft),
    /// Nowhere when nobody can see so well.
    wet: At(Wet),
    soft_first: u32,
    soft_count: u32,
    /// The first of its own pictures.
    picture: u32,
    unused: u32 = 0,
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
    shift_scale: f32,
    mode: Mode,
    queue: i32,

    pub const Mode = packed struct(u32) {
        see: enum(u2) { solid, cut_out, clear, _ },
        both_sides: bool,
        writes_depth: bool,
        toon: bool,
        /// 0 for none, 1 as wide as the world says, 2 as wide as the screen says.
        line: u27,
    };

    pub fn clear(self: Toon) bool {
        return self.mode.see == .clear;
    }

    pub fn outlined(self: Toon) bool {
        return self.mode.line != 0 and self.outline_width > 0 and !self.clear();
    }
};

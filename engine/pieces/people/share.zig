/// The most that are drawn in one picture.
pub const max_bodies = 128;

/// What a game says about its people, in the memory that it shares with the engine.
pub const Share = extern struct {
    /// Characters that the engine has loaded.
    model_count: u32,
    /// Whoever is in this picture.
    body_count: u32,
    bodies: [max_bodies]DrawBody,

    /// Before the game says who is in the next picture.
    pub fn clear(self: *Share) void {
        self.body_count = 0;
    }

    pub fn shown(self: *const Share) []const DrawBody {
        return self.bodies[0..@min(self.body_count, max_bodies)];
    }
};

/// A place on something long, in metres: how far along it and how far up its middle is, and how thick it is there.
pub const Grip = extern struct { far: f32 = 0, up: f32 = 0, thick: f32 = 0 };

/// One character to draw. The engine moves its bones, hair and face.
pub const DrawBody = extern struct {
    feet: [3]f32,
    yaw: f32,
    velocity: [3]f32,
    pitch: f32,
    /// Tells characters apart from one picture to the next.
    key: u32,
    model: u32,
    /// An expression by number.
    mood: u32 = 255,
    /// How much of `aa`, `ih`, `ou`, `ee` and `oh` the mouth shows while it talks. Whoever knows what is said decides that.
    mouth: [5]f32 = @splat(0),
    /// How far the knees are bent, from 0 to 1.
    bent: f32 = 0,
    /// Something long in both hands: where it begins, where it points, and what each hand closes around.
    bar: [3]f32 = @splat(0),
    bar_yaw: f32 = 0,
    bar_pitch: f32 = 0,
    right_hand: Grip = .{},
    left_hand: Grip = .{},
    /// Something that pushes the upper body right now, and which way. A blow is about as long as 1.
    push: [3]f32 = @splat(0),
    holds_bar: bool = false,
    grounded: bool = true,
    /// Nothing holds it up any more: it falls, and lies wherever that ends.
    limp: bool = false,
};

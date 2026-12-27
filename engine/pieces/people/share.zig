const Expression = @import("parts.zig").Expression;

/// The most that are drawn in one picture.
pub const max_bodies = 128;

/// What a game says about its people, in the memory that it shares with the engine.
pub const Share = extern struct {
    /// Characters that the engine has loaded.
    model_count: u32,
    /// Whoever is in this picture.
    body_count: u32,
    bodies: [max_bodies]DrawBody,
    /// Whoever was limp in the last picture. The engine says where physics has brought them.
    fallen_count: u32,
    fallen: [max_bodies]Fallen,

    /// Before the game says who is in the next picture.
    pub fn clear(self: *Share) void {
        self.body_count = 0;
    }

    /// Before somebody looks from elsewhere.
    pub fn leaveEye(self: *Share) void {
        var kept: u32 = 0;
        for (self.shown()) |body| {
            if (body.only_arms) continue;
            self.bodies[kept] = body;
            kept += 1;
        }
        self.body_count = kept;
    }

    /// Whether only the arms of whoever has this key are drawn, for themselves.
    pub fn isBeforeEye(self: *const Share, key: u32) bool {
        for (self.shown()) |body| if (body.key == key) return body.only_arms;
        return false;
    }

    pub fn shown(self: *const Share) []const DrawBody {
        return self.bodies[0..@min(self.body_count, max_bodies)];
    }

    /// Where somebody lies, by the key with which they were drawn.
    pub fn hipsOf(self: *const Share, key: u32) ?[3]f32 {
        for (self.fallen[0..@min(self.fallen_count, max_bodies)]) |one| if (one.key == key) return one.hips;
        return null;
    }
};

pub const Fallen = extern struct { key: u32, hips: [3]f32 };

/// Where a hand closes around something, in metres to the right, up and ahead of where that begins.
pub const Grip = extern struct {
    /// Whether there is anything in this hand.
    is_closed: bool = false,
    place: [3]f32 = @splat(0),
    /// From left to right, and at a right angle to that and to the way it goes. It is round when it is not said how deep.
    thick: f32 = 0,
    deep: f32 = 0,
    /// How far it stands up from the way that the whole thing points, in radians.
    stands: f32 = 0,
    /// How much the hand comes from above, from 0 to 1.
    over: f32 = 0,
    /// How much it holds with the tips of the fingers alone, from 0 to 1.
    tips: f32 = 0,
    /// Where the first finger points, if it does not close with the others.
    points_at: [3]f32 = @splat(0),
    points: bool = false,
};

/// What somebody climbs.
pub const Ladder = extern struct {
    /// Between its two rails and its two ends.
    middle: [3]f32 = @splat(0),
    /// Where a climber looks.
    yaw: f32 = 0,
    wide: f32 = 0.45,
    /// From its lower to its upper end.
    long: f32 = 0,
    /// From one rung to the next.
    gap: f32 = 0.3,
};

/// What somebody sits on. It leans with whatever it belongs to.
pub const Seat = extern struct {
    /// Where the hips are, and which way it looks.
    place: [3]f32 = @splat(0),
    yaw: f32 = 0,
    pitch: f32 = 0,
    roll: f32 = 0,
    /// Where the right ankle is, to the right, up and ahead of the hips. The left one is on the other side.
    foot: [3]f32 = @splat(0),
    /// How far the back leans ahead, in radians.
    leans: f32 = 0,
};

/// One character to draw. The engine moves its bones, hair and face.
pub const DrawBody = extern struct {
    /// Or the eye of somebody of whom only the arms are drawn.
    feet: [3]f32,
    yaw: f32,
    velocity: [3]f32,
    pitch: f32,
    /// Tells characters apart from one picture to the next.
    key: u32,
    model: u32,
    /// Which of those who can wear this body.
    somebody: u32 = 0,
    /// How dark their skin is, from 0 to 1. Below 0 it is as their file says.
    tone: f32 = -1,
    /// What the face shows besides what it does by itself.
    mood: Expression = .neutral,
    /// How much of `aa`, `ih`, `ou`, `ee` and `oh` the mouth shows while it talks. Whoever knows what is said decides that.
    mouth: [5]f32 = @splat(0),
    /// How high the eyes are above the feet, in metres. Back and knees bend for it. With 0 they stand upright.
    eyes: f32 = 0,
    /// Something in one or both hands: where it begins, where it points, and what each hand closes around.
    held: [3]f32 = @splat(0),
    held_yaw: f32 = 0,
    held_pitch: f32 = 0,
    held_roll: f32 = 0,
    right_hand: Grip = .{},
    left_hand: Grip = .{},
    /// Something that pushes the upper body right now, and which way. A blow is about as long as 1.
    push: [3]f32 = @splat(0),
    /// How far the upper body leans to the right to look past something, in radians.
    leans: f32 = 0,
    ladder: Ladder = .{},
    /// Hands and feet are on the ladder, and not on what it holds.
    climbs: bool = false,
    seat: Seat = .{},
    /// On the seat, wherever the feet are.
    sits: bool = false,
    grounded: bool = true,
    /// Nothing holds it up any more: it falls, and lies wherever that ends.
    limp: bool = false,
    /// As they see themself: only the arms, which hang below the eye and reach for what they hold.
    only_arms: bool = false,
};

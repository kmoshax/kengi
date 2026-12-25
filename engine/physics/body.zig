const math = @import("math");
const Form = @import("form.zig").Form;

/// Something solid that can be pushed. It is about as heavy everywhere, so it turns around its middle.
pub const Body = extern struct {
    form: Form,
    mass: f32,
    friction: f32 = 0.6,
    /// How much of its speed it keeps when it hits something: 0 to 1.
    bounce: f32 = 0,

    position: [3]f32 = @splat(0),
    rotation: [4]f32 = math.rotation.none,
    velocity: [3]f32 = @splat(0),
    /// Around which axis and how fast, in radians each second.
    spin: [3]f32 = @splat(0),
};

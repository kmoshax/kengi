//! What a player does with the keyboard and the mouse. The game says what its buttons are called and which keys press them.

pub const max_buttons = 16;
/// Keys that press the same button.
pub const max_keys = 4;

pub const Input = extern struct {
    /// x is right, y is forward, each from -1 to 1.
    move: [2]f32 = @splat(0),
    yaw: f32 = 0,
    pitch: f32 = 0,
    /// One bit for each button of the game.
    buttons: u32 = 0,
    /// The number key pressed last, or where the mouse wheel stands: 0 to 8.
    pick: f32 = 0,
    /// The server tick this player was looking at when pressing the keys. Zero means the current one.
    seen: u32 = 0,

    pub fn held(self: Input, button: u5) bool {
        return self.buttons >> button & 1 != 0;
    }

    pub fn press(self: *Input, button: u5) void {
        self.buttons |= @as(u32, 1) << button;
    }
};

pub const Button = extern struct {
    keys: [max_keys]Key = @splat(.none),
};

pub const Key = enum(u8) {
    none,
    left_mouse,
    right_mouse,
    middle_mouse,
    space,
    tab,
    enter,
    left_ctrl,
    left_shift,
    left_alt,
    up,
    down,
    left,
    right,
    a,
    b,
    c,
    d,
    e,
    f,
    g,
    h,
    i,
    j,
    k,
    l,
    m,
    n,
    o,
    p,
    q,
    r,
    s,
    t,
    u,
    v,
    w,
    x,
    y,
    z,
};

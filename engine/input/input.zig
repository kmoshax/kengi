//! What a player does with the keyboard and the mouse. What each key means is the game's own affair.

pub const Input = extern struct {
    /// x is right, y is forward, each from -1 to 1.
    move: [2]f32 = @splat(0),
    yaw: f32 = 0,
    pitch: f32 = 0,
    /// One bit for each key that is down.
    keys: u64 = 0,
    /// The number key pressed last, or where the mouse wheel stands: 0 to 8.
    pick: u8 = 0,
    /// The server tick this player was looking at when pressing the keys. Zero means the current one.
    seen: u32 = 0,
    /// Nobody sits there. A game that knows better what to press may do it itself.
    is_bot: bool = false,

    pub fn press(self: *Input, key: Key) void {
        self.keys |= bitOf(key);
    }
};

pub fn bitOf(key: Key) u64 {
    return @as(u64, 1) << @backingInt(key);
}

pub const Key = enum(u6) {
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

//! What a player does with the keyboard, the mouse and a gamepad. What each key means is the game's own affair.
const std = @import("std");

pub const Input = extern struct {
    /// Where the player looks, up to `steepest` up and down. The mouse turns it while it is held, and the right stick.
    yaw: f32 = 0,
    pitch: f32 = 0,
    /// Each is right and forward, from -1 to 1.
    left_stick: [2]f32 = @splat(0),
    right_stick: [2]f32 = @splat(0),
    /// Where the mouse points while it is free: right and up from the middle of the picture, in halves of its height.
    pointer: [2]f32 = @splat(0),
    /// Steps of the mouse wheel in this tick, away from the player.
    wheel: i8 = 0,
    /// Nobody sits there. A game that knows better what to press may do it itself.
    is_bot: bool = false,
    keys: Keys = .{},
    /// The server tick this player was looking at when pressing the keys. Zero means the current one.
    seen: u32 = 0,
    said: Said = .{},
};

/// Something that no key can say, such as what was chosen in a menu. What it means is the game's own affair.
pub const Said = extern struct {
    /// Another one for each type of the game, and 0 when nothing is said.
    meaning: u32 = 0,
    count: u32 = 0,
    numbers: [most_said]i64 = @splat(0),

    pub fn all(self: *const Said) []const i64 {
        return self.numbers[0..@min(self.count, most_said)];
    }
};

pub const most_said = 8;

pub const steepest = 1.5;

/// Whom the mouse belongs to. While it is held it turns the look and nobody sees it, and while it is free it points at the picture.
pub const Mouse = enum(u32) { held, free };

/// Those that are down.
pub const Keys = extern struct {
    bits: [2]u64 = @splat(0),

    pub fn add(self: *Keys, key: Key) void {
        const number: u8 = @backingInt(key);
        self.bits[number / 64] |= @as(u64, 1) << @truncate(number);
    }

    pub fn remove(self: *Keys, key: Key) void {
        const number: u8 = @backingInt(key);
        self.bits[number / 64] &= ~(@as(u64, 1) << @truncate(number));
    }

    pub fn has(self: Keys, key: Key) bool {
        const number: u8 = @backingInt(key);
        return self.bits[number / 64] >> @truncate(number) & 1 != 0;
    }

    pub fn without(self: Keys, others: Keys) Keys {
        return .{ .bits = .{ self.bits[0] & ~others.bits[0], self.bits[1] & ~others.bits[1] } };
    }

    pub fn both(self: Keys, others: Keys) Keys {
        return .{ .bits = .{ self.bits[0] & others.bits[0], self.bits[1] & others.bits[1] } };
    }

    pub fn either(self: Keys, others: Keys) Keys {
        return .{ .bits = .{ self.bits[0] | others.bits[0], self.bits[1] | others.bits[1] } };
    }

    pub fn count(self: Keys) u8 {
        return @popCount(self.bits[0]) + @popCount(self.bits[1]);
    }
};

pub const key_count = std.enums.values(Key).len;

pub const Key = enum(u8) {
    left_mouse,
    right_mouse,
    middle_mouse,
    space,
    tab,
    enter,
    backspace,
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
    one,
    two,
    three,
    four,
    five,
    six,
    seven,
    eight,
    nine,
    zero,
    period,
    f1,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    f10,
    f11,
    f12,
    /// The four buttons of a gamepad under the right thumb, by where they lie.
    pad_south,
    pad_east,
    pad_west,
    pad_north,
    pad_up,
    pad_down,
    pad_left,
    pad_right,
    left_shoulder,
    right_shoulder,
    left_trigger,
    right_trigger,
    /// A stick that is pressed down.
    left_thumb,
    right_thumb,
    pad_start,
    pad_back,
    /// Belongs to the engine, which lets go of the mouse and then ends, until a game asks for it.
    escape,
};

/// Somebody wants to press `key` for what usually another one does.
pub const Swap = extern struct { key: Key, in_place_of: Key };

/// All of them, for one person.
pub const Swaps = extern struct {
    count: u32 = 0,
    list: [64]Swap = undefined,

    pub fn add(self: *Swaps, swap: Swap) void {
        if (self.count == self.list.len) return;
        self.list[self.count] = swap;
        self.count += 1;
    }

    /// What the match hears when these are down. A key that is in any of the swaps no longer means itself.
    pub fn meaningOf(self: *const Swaps, pressed: Keys) Keys {
        var meant = pressed;
        for (self.list[0..self.count]) |swap| {
            meant.remove(swap.key);
            meant.remove(swap.in_place_of);
        }
        for (self.list[0..self.count]) |swap| if (pressed.has(swap.key)) meant.add(swap.in_place_of);
        return meant;
    }
};

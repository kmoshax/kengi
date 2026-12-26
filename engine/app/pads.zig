//! The first gamepad that is there.
const std = @import("std");
const Key = @import("input").Key;
const c = @import("vulkan").c;

/// A stick that nobody touches does not stand exactly in the middle.
const loose = 0.16;
/// A trigger counts as a key once it is pulled this far.
const pulled = 0.4;

pub fn has(key: Key) bool {
    return switch (key) {
        .left_trigger, .right_trigger => true,
        else => buttonOf(key) != null,
    };
}

fn buttonOf(key: Key) ?c.SDL_GamepadButton {
    return switch (key) {
        .pad_south => c.SDL_GAMEPAD_BUTTON_SOUTH,
        .pad_east => c.SDL_GAMEPAD_BUTTON_EAST,
        .pad_west => c.SDL_GAMEPAD_BUTTON_WEST,
        .pad_north => c.SDL_GAMEPAD_BUTTON_NORTH,
        .pad_up => c.SDL_GAMEPAD_BUTTON_DPAD_UP,
        .pad_down => c.SDL_GAMEPAD_BUTTON_DPAD_DOWN,
        .pad_left => c.SDL_GAMEPAD_BUTTON_DPAD_LEFT,
        .pad_right => c.SDL_GAMEPAD_BUTTON_DPAD_RIGHT,
        .left_shoulder => c.SDL_GAMEPAD_BUTTON_LEFT_SHOULDER,
        .right_shoulder => c.SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER,
        .left_thumb => c.SDL_GAMEPAD_BUTTON_LEFT_STICK,
        .right_thumb => c.SDL_GAMEPAD_BUTTON_RIGHT_STICK,
        .pad_start => c.SDL_GAMEPAD_BUTTON_START,
        .pad_back => c.SDL_GAMEPAD_BUTTON_BACK,
        else => null,
    };
}

pub const Pad = struct {
    opened: ?*c.SDL_Gamepad = null,

    /// One was plugged in or pulled out.
    pub fn change(self: *Pad) void {
        if (self.opened) |pad| {
            if (c.SDL_GamepadConnected(pad)) return;
            c.SDL_CloseGamepad(pad);
            self.opened = null;
        }

        var count: c_int = 0;
        const all = c.SDL_GetGamepads(&count) orelse return;
        defer c.SDL_free(all);
        if (count > 0) self.opened = c.SDL_OpenGamepad(all[0]);
    }

    pub fn isDown(self: Pad, key: Key) bool {
        const pad = self.opened orelse return false;
        return switch (key) {
            .left_trigger => axis(pad, c.SDL_GAMEPAD_AXIS_LEFT_TRIGGER) > pulled,
            .right_trigger => axis(pad, c.SDL_GAMEPAD_AXIS_RIGHT_TRIGGER) > pulled,
            else => c.SDL_GetGamepadButton(pad, buttonOf(key) orelse return false),
        };
    }

    /// Right and forward, each from -1 to 1. Near the middle it is finer than at its end.
    pub fn stick(self: Pad, side: enum { left, right }) [2]f32 {
        const pad = self.opened orelse return @splat(0);
        const x, const y = switch (side) {
            .left => .{ axis(pad, c.SDL_GAMEPAD_AXIS_LEFTX), -axis(pad, c.SDL_GAMEPAD_AXIS_LEFTY) },
            .right => .{ axis(pad, c.SDL_GAMEPAD_AXIS_RIGHTX), -axis(pad, c.SDL_GAMEPAD_AXIS_RIGHTY) },
        };
        const far = @sqrt(x * x + y * y);
        if (far < loose) return @splat(0);
        const part = @min((far - loose) / (1 - loose), 1);
        return .{ x / far * part * part, y / far * part * part };
    }

    fn axis(pad: *c.SDL_Gamepad, which: c.SDL_GamepadAxis) f32 {
        return @max(-1, @as(f32, @floatFromInt(c.SDL_GetGamepadAxis(pad, which))) / 32767);
    }
};

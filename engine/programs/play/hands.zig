//! What the player presses, and where the mouse and the sticks go.
const std = @import("std");
const input = @import("input");
const c = @import("vulkan").c;
const pads = @import("pads.zig");
const Pad = pads.Pad;

/// Radians for each step of the mouse, for whoever sees as much as `usual_view`.
const mouse_speed = 0.0022;
/// Radians in a second, with the stick at its end.
const stick_speed = 3.4;
const usual_view = 1.2;

pub const Hands = struct {
    window: *c.SDL_Window,
    input: input.Input = .{},
    /// Somebody plays, and is not busy with another window.
    is_playing: bool = false,
    /// What the game wants, and what it shows: how much of the world can be seen from top to bottom, in radians.
    mouse: input.Mouse = .held,
    view: f32 = usual_view,
    /// Compared with what is usual.
    speed: f32 = 1,
    /// A game that has something to show for it wants to know when Escape is pressed.
    escape_is_taken: bool = false,
    pad: Pad = .{},

    /// `dt` is the time since the last picture.
    pub fn read(self: *Hands, dt: f32) enum { play, resized, leave } {
        var resized = false;
        self.input.wheel = 0;
        var event: c.SDL_Event = undefined;
        while (c.SDL_PollEvent(&event)) switch (event.type) {
            c.SDL_EVENT_QUIT => return .leave,
            c.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED => resized = true,
            c.SDL_EVENT_KEY_DOWN => if (event.key.key == c.SDLK_ESCAPE and !self.escape_is_taken) {
                // Once to let go of the mouse, twice to leave.
                if (!self.is_playing) return .leave;
                self.play(false);
            },
            c.SDL_EVENT_MOUSE_BUTTON_DOWN => self.play(true),
            c.SDL_EVENT_WINDOW_FOCUS_LOST => self.play(false),
            // A touchpad turns by small parts of a step, and SDL counts them together.
            c.SDL_EVENT_MOUSE_WHEEL => self.input.wheel +|= @intCast(std.math.clamp(event.wheel.integer_y, -100, 100)),
            c.SDL_EVENT_MOUSE_MOTION => if (self.isHeld()) self.turn(-event.motion.xrel * mouse_speed, -event.motion.yrel * mouse_speed),
            c.SDL_EVENT_GAMEPAD_ADDED, c.SDL_EVENT_GAMEPAD_REMOVED => self.pad.change(),
            else => {},
        };
        self.readAll(dt);
        return if (resized) .resized else .play;
    }

    pub fn play(self: *Hands, on: bool) void {
        self.is_playing = on;
        self.follow(self.mouse, self.view);
    }

    /// The game may change its mind with every picture.
    pub fn follow(self: *Hands, mouse: input.Mouse, view: f32) void {
        self.mouse = mouse;
        self.view = view;
        if (c.SDL_GetWindowRelativeMouseMode(self.window) != self.isHeld()) {
            _ = c.SDL_SetWindowRelativeMouseMode(self.window, self.isHeld());
        }
    }

    pub fn look(self: *Hands, yaw: f32, pitch: f32) void {
        self.input.yaw = yaw;
        self.input.pitch = std.math.clamp(pitch, -input.steepest, input.steepest);
    }

    fn isHeld(self: *const Hands) bool {
        return self.is_playing and self.mouse == .held;
    }

    /// The same step goes equally far over the picture, however near everything looks.
    fn turn(self: *Hands, left: f32, up: f32) void {
        const part = self.speed * @tan(self.view / 2) / @tan(usual_view / 2.0);
        self.input.yaw += left * part;
        self.input.pitch = std.math.clamp(self.input.pitch + up * part, -input.steepest, input.steepest);
    }

    fn readAll(self: *Hands, dt: f32) void {
        self.input.keys = .{};
        self.input.left_stick = @splat(0);
        self.input.right_stick = @splat(0);
        if (!self.is_playing) return;

        const keys = c.SDL_GetKeyboardState(null);
        var at: [2]f32 = undefined;
        const buttons = c.SDL_GetMouseState(&at[0], &at[1]);
        for (std.enums.values(input.Key)) |key| {
            if (isDown(key, keys, buttons) or self.pad.isDown(key)) self.input.keys.add(key);
        }

        self.input.left_stick = self.pad.stick(.left);
        self.input.right_stick = self.pad.stick(.right);
        if (self.isHeld()) {
            const aside, const up = self.input.right_stick;
            self.turn(-aside * stick_speed * dt, up * stick_speed * dt);
        } else self.input.pointer = self.onPicture(at);
    }

    fn onPicture(self: *const Hands, at: [2]f32) [2]f32 {
        var wide: c_int = 0;
        var high: c_int = 0;
        if (!c.SDL_GetWindowSize(self.window, &wide, &high) or high == 0) return @splat(0);
        const half: [2]f32 = .{ @as(f32, @floatFromInt(wide)) / 2, @as(f32, @floatFromInt(high)) / 2 };
        return .{ (at[0] - half[0]) / half[1], (half[1] - at[1]) / half[1] };
    }

    fn isDown(key: input.Key, keys: anytype, mouse: c.SDL_MouseButtonFlags) bool {
        return switch (key) {
            .left_mouse => mouse & c.SDL_BUTTON_LMASK != 0,
            .right_mouse => mouse & c.SDL_BUTTON_RMASK != 0,
            .middle_mouse => mouse & c.SDL_BUTTON_MMASK != 0,
            .enter => keys[c.SDL_SCANCODE_RETURN],
            .left_ctrl => keys[c.SDL_SCANCODE_LCTRL],
            .left_shift => keys[c.SDL_SCANCODE_LSHIFT],
            .left_alt => keys[c.SDL_SCANCODE_LALT],
            .one => keys[c.SDL_SCANCODE_1],
            .two => keys[c.SDL_SCANCODE_2],
            .three => keys[c.SDL_SCANCODE_3],
            .four => keys[c.SDL_SCANCODE_4],
            .five => keys[c.SDL_SCANCODE_5],
            .six => keys[c.SDL_SCANCODE_6],
            .seven => keys[c.SDL_SCANCODE_7],
            .eight => keys[c.SDL_SCANCODE_8],
            .nine => keys[c.SDL_SCANCODE_9],
            .zero => keys[c.SDL_SCANCODE_0],
            inline else => |other| if (comptime pads.has(other)) false else keys[@field(c, "SDL_SCANCODE_" ++ upperCase(@tagName(other)))],
        };
    }

    fn upperCase(comptime text: []const u8) []const u8 {
        comptime var out: [text.len]u8 = undefined;
        _ = comptime std.ascii.upperString(&out, text);
        const done = out;
        return &done;
    }
};

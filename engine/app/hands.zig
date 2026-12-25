const std = @import("std");
const input = @import("input");
const c = @import("vulkan").c;

/// Radians for each step of the mouse, for whoever sees as much as `usual_view`.
const mouse_speed = 0.0022;
const usual_view = 1.2;

/// What the player presses and where the mouse goes.
pub const Hands = struct {
    window: *c.SDL_Window,
    input: input.Input = .{},
    /// The mouse belongs to the game.
    held: bool = false,
    /// How much of the world can be seen from top to bottom, in radians.
    view: f32 = usual_view,

    pub fn hold(self: *Hands, on: bool) void {
        self.held = on;
        _ = c.SDL_SetWindowRelativeMouseMode(self.window, on);
    }

    /// Everything since the last picture.
    pub fn read(self: *Hands) enum { play, resized, leave } {
        var resized = false;
        var event: c.SDL_Event = undefined;
        while (c.SDL_PollEvent(&event)) switch (event.type) {
            c.SDL_EVENT_QUIT => return .leave,
            c.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED => resized = true,
            c.SDL_EVENT_KEY_DOWN => if (event.key.key == c.SDLK_ESCAPE) {
                // Once to let go of the mouse, twice to leave.
                if (!self.held) return .leave;
                self.hold(false);
            },
            c.SDL_EVENT_MOUSE_BUTTON_DOWN => if (!self.held) self.hold(true),
            c.SDL_EVENT_WINDOW_FOCUS_LOST => self.hold(false),
            c.SDL_EVENT_MOUSE_WHEEL => self.input.pick = nextPick(self.input.pick, event.wheel.integer_y),
            c.SDL_EVENT_MOUSE_MOTION => if (self.held) {
                self.input.yaw -= event.motion.xrel * self.turn();
                self.input.pitch = std.math.clamp(self.input.pitch - event.motion.yrel * self.turn(), -1.5, 1.5);
            },
            else => {},
        };
        self.readKeys();
        return if (resized) .resized else .play;
    }

    /// The same step of the mouse goes equally far over the picture, however near everything looks.
    fn turn(self: Hands) f32 {
        return mouse_speed * @tan(self.view / 2) / @tan(usual_view / 2.0);
    }

    /// A touchpad turns by small parts of a step, and SDL counts them together.
    fn nextPick(pick: u8, steps: i32) u8 {
        return @intCast(@mod(pick - steps, 9));
    }

    fn readKeys(self: *Hands) void {
        self.input.move = .{ 0, 0 };
        self.input.keys = 0;
        if (!self.held) return;

        const keys = c.SDL_GetKeyboardState(null);
        const mouse = c.SDL_GetMouseState(null, null);
        self.input.move = .{
            between(keys, c.SDL_SCANCODE_A, c.SDL_SCANCODE_D),
            between(keys, c.SDL_SCANCODE_S, c.SDL_SCANCODE_W),
        };
        for (std.enums.values(input.Key)) |key| {
            if (isDown(key, keys, mouse)) self.input.press(key);
        }
        for (0..9) |digit| {
            if (keys[@as(usize, c.SDL_SCANCODE_1) + digit]) self.input.pick = @intCast(digit);
        }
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
            inline else => |other| keys[@field(c, "SDL_SCANCODE_" ++ upperCase(@tagName(other)))],
        };
    }

    fn upperCase(comptime text: []const u8) []const u8 {
        comptime var out: [text.len]u8 = undefined;
        _ = comptime std.ascii.upperString(&out, text);
        const done = out;
        return &done;
    }

    /// -1 while only `less` is down, 1 while only `more` is.
    fn between(keys: anytype, less: usize, more: usize) f32 {
        if (keys[less] == keys[more]) return 0;
        return if (keys[more]) 1 else -1;
    }
};

//! Playing in a window, with the keyboard and the mouse.
const std = @import("std");
const net = @import("network");
const draw = @import("renderer");
const vulkan = @import("vulkan");
const Input = @import("input").Input;
const Button = @import("input").Button;
const Key = @import("input").Key;
const Options = @import("options.zig").Options;
const running = @import("match.zig");
const Player = running.Player;
const Shaders = running.Shaders;
const seconds = running.seconds;
const c = vulkan.c;

pub fn play(gpa: std.mem.Allocator, io: std.Io, o: Options) !void {
    if (!c.SDL_Init(c.SDL_INIT_VIDEO)) return error.NoWindow;
    defer c.SDL_Quit();
    const window = c.SDL_CreateWindow("kengi", @intCast(o.width), @intCast(o.height), c.SDL_WINDOW_VULKAN | c.SDL_WINDOW_RESIZABLE | c.SDL_WINDOW_HIGH_PIXEL_DENSITY) orelse return error.NoWindow;
    defer c.SDL_DestroyWindow(window);

    var shaders: Shaders = .{ .path = o.shaders };
    var r = try running.renderer(gpa, io, o, &shaders, window);
    defer r.deinit();
    var p: Player = undefined;
    try p.start(gpa, io, o);
    defer p.end();

    var hands: Hands = .{ .window = window };
    hands.hold(true);
    const began = net.now(io);
    var last = began;
    var title: Title = .{ .window = window, .since = 0 };
    defer std.debug.print("{d} pictures in {d:.0} s\n", .{ r.count, seconds(net.now(io) - began) });
    while (true) {
        const shared = p.host.shared;
        switch (hands.read(shared.buttons[0..shared.button_count])) {
            .play => {},
            .resized => if (r.window) |*w| {
                w.old = true;
            },
            .leave => return,
        }
        if (shaders.read(gpa, io) catch null) |new| {
            defer gpa.free(new);
            r.setShaders(new) catch |err| std.log.err("the new shaders do not work ({t}), keeping the old ones", .{err});
        }
        const time = net.now(io);
        const dt = seconds(time - last);
        last = time;
        p.advance(hands.input, dt);
        if (p.client.state == .refused or p.client.state == .lost) return error.NoConnection;
        try p.draw(&r, null, seconds(time - began));
        try title.count(&r, time);
    }
}

/// What the player presses and where the mouse goes.
const Hands = struct {
    window: *c.SDL_Window,
    input: Input = .{},
    /// The mouse belongs to the game.
    held: bool = true,

    /// Radians for each step of the mouse.
    const turn = 0.0022;

    fn hold(h: *Hands, on: bool) void {
        h.held = on;
        _ = c.SDL_SetWindowRelativeMouseMode(h.window, on);
    }
    /// Everything since the last picture.
    fn read(h: *Hands, buttons: []const Button) enum { play, resized, leave } {
        var resized = false;
        var e: c.SDL_Event = undefined;
        while (c.SDL_PollEvent(&e)) switch (e.type) {
            c.SDL_EVENT_QUIT => return .leave,
            c.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED => resized = true,
            c.SDL_EVENT_KEY_DOWN => if (e.key.key == c.SDLK_ESCAPE) {
                // Once to let go of the mouse, twice to leave.
                if (!h.held) return .leave;
                h.hold(false);
            },
            c.SDL_EVENT_MOUSE_BUTTON_DOWN => if (!h.held) h.hold(true),
            c.SDL_EVENT_WINDOW_FOCUS_LOST => h.hold(false),
            c.SDL_EVENT_MOUSE_WHEEL => h.input.pick = @mod(h.input.pick - std.math.sign(e.wheel.y), 9),
            c.SDL_EVENT_MOUSE_MOTION => if (h.held) {
                h.input.yaw -= e.motion.xrel * turn;
                h.input.pitch = std.math.clamp(h.input.pitch - e.motion.yrel * turn, -1.5, 1.5);
            },
            else => {},
        };
        const keys = c.SDL_GetKeyboardState(null);
        const mouse = c.SDL_GetMouseState(null, null);
        const i = &h.input;
        i.move = if (h.held) .{ between(keys, c.SDL_SCANCODE_A, c.SDL_SCANCODE_D), between(keys, c.SDL_SCANCODE_S, c.SDL_SCANCODE_W) } else .{ 0, 0 };
        i.buttons = 0;
        if (h.held) for (buttons, 0..) |button, n| {
            for (button.keys) |key| if (isDown(key, keys, mouse)) i.press(@intCast(n));
        };
        for (0..9) |n| if (keys[@as(usize, c.SDL_SCANCODE_1) + n]) {
            i.pick = @floatFromInt(n);
        };
        return if (resized) .resized else .play;
    }
    fn isDown(key: Key, keys: anytype, mouse: c.SDL_MouseButtonFlags) bool {
        return switch (key) {
            .none => false,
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
        return @as(f32, @floatFromInt(@intFromBool(keys[more]))) - @as(f32, @floatFromInt(@intFromBool(keys[less])));
    }
};

/// Shows in the title how fast it runs, once a second.
const Title = struct {
    window: *c.SDL_Window,
    since: i96,
    frames: u32 = 0,

    fn count(t: *Title, r: *const draw.Renderer, time: i96) !void {
        t.frames += 1;
        if (time - t.since <= std.time.ns_per_s) return;
        var text: [320]u8 = undefined;
        const line = try std.fmt.bufPrintSentinel(&text, "kengi   {d:.0} fps   GPU {d:.2} ms   {s}", .{
            @as(f32, @floatFromInt(t.frames)) / seconds(time - t.since),
            r.gpu_ms,
            std.mem.sliceTo(&r.gpu.name, 0),
        }, 0);
        _ = c.SDL_SetWindowTitle(t.window, line.ptr);
        t.since = time;
        t.frames = 0;
    }
};

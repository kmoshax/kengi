//! The engine program: reads the options, opens the window, and plays.
const std = @import("std");
const kit = @import("kit");
const net = @import("net.zig");
const check = @import("check.zig");
const options = @import("options.zig");
const Options = options.Options;
const Pack = @import("pack.zig").Pack;
const Model = @import("body.zig").Model;
const Renderer = @import("draw.zig").Renderer;
const running = @import("match.zig");
const Match = running.Match;
const Player = running.Player;
const Shaders = running.Shaders;
const seconds = running.seconds;
const c = @import("vk.zig").c;

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var o = Options.read(args) catch {
        std.debug.print("{s}", .{options.help});
        return 2;
    };
    if (o.map.len > 0) o.world = try Pack.read(init.gpa, init.io, o.map);
    defer if (o.world) |w| w.free(init.gpa);
    if (o.characters.len > 0) {
        var list: std.ArrayList(Model) = .empty;
        var names = std.mem.tokenizeScalar(u8, o.characters, ',');
        while (names.next()) |name| try list.append(init.arena.allocator(), Model.read(init.arena.allocator(), init.io, name) catch |e| {
            std.log.err("cannot use the character {s}: {t}", .{ name, e });
            return 2;
        });
        o.models = list.items;
    }
    switch (o.mode) {
        .serve => {
            var match: Match = undefined;
            try match.start(init.gpa, init.io, o);
            std.log.info("waiting for players on port {d}", .{o.port});
            match.thread.join();
        },
        .join => try play(init.gpa, init.io, o),
        .play => {
            var match: Match = undefined;
            try match.start(init.gpa, init.io, o);
            defer match.end();
            try play(init.gpa, init.io, o);
        },
        .check => return check.run(init.gpa, init.io, o),
    }
    return 0;
}

fn play(gpa: std.mem.Allocator, io: std.Io, o: Options) !void {
    if (!c.SDL_Init(c.SDL_INIT_VIDEO)) return error.NoWindow;
    defer c.SDL_Quit();
    const window = c.SDL_CreateWindow("kengi", @intCast(o.width), @intCast(o.height), c.SDL_WINDOW_VULKAN | c.SDL_WINDOW_RESIZABLE | c.SDL_WINDOW_HIGH_PIXEL_DENSITY) orelse return error.NoWindow;
    defer c.SDL_DestroyWindow(window);

    var shaders: Shaders = .{ .path = o.shaders };
    const code = try shaders.read(gpa, io) orelse return error.NoShaders;
    var r = blk: {
        defer gpa.free(code);
        break :blk try Renderer.init(window, o.gpu, o.width, o.height, !o.fast, code);
    };
    defer r.deinit();
    if (o.world) |w| try r.setMap(gpa, w);
    try r.setModels(gpa, o.models);
    var p: Player = undefined;
    try p.start(gpa, io, o);
    defer p.end();

    _ = c.SDL_SetWindowRelativeMouseMode(window, true);
    var held = true;
    var input: kit.Input = .{};
    const began = net.now(io);
    var last = began;
    var title_at: i96 = 0;
    var frames: u32 = 0;
    defer std.debug.print("{d} pictures in {d:.0} s\n", .{ r.count, seconds(net.now(io) - began) });
    while (true) {
        var e: c.SDL_Event = undefined;
        while (c.SDL_PollEvent(&e)) switch (e.type) {
            c.SDL_EVENT_QUIT => return,
            c.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED => r.windowChanged(),
            c.SDL_EVENT_KEY_DOWN => if (e.key.key == c.SDLK_ESCAPE) {
                // Once to let go of the mouse, twice to leave.
                if (!held) return;
                held = false;
                _ = c.SDL_SetWindowRelativeMouseMode(window, false);
            },
            c.SDL_EVENT_MOUSE_BUTTON_DOWN => if (!held) {
                held = true;
                _ = c.SDL_SetWindowRelativeMouseMode(window, true);
            },
            c.SDL_EVENT_WINDOW_FOCUS_LOST => {
                held = false;
                _ = c.SDL_SetWindowRelativeMouseMode(window, false);
            },
            c.SDL_EVENT_MOUSE_WHEEL => input.pick = @mod(input.pick - std.math.sign(e.wheel.y), 9),
            c.SDL_EVENT_MOUSE_MOTION => if (held) {
                const turn = 0.0022;
                input.yaw -= e.motion.xrel * turn;
                input.pitch = std.math.clamp(input.pitch - e.motion.yrel * turn, -1.5, 1.5);
            },
            else => {},
        };
        const keys = c.SDL_GetKeyboardState(null);
        const down = struct {
            fn down(k: @TypeOf(keys), a: c_int, b: c_int) f32 {
                return @as(f32, @floatFromInt(@intFromBool(k[@intCast(b)]))) - @as(f32, @floatFromInt(@intFromBool(k[@intCast(a)])));
            }
        }.down;
        input.move = if (held) .{ down(keys, c.SDL_SCANCODE_A, c.SDL_SCANCODE_D), down(keys, c.SDL_SCANCODE_S, c.SDL_SCANCODE_W) } else .{ 0, 0 };
        input.jump = held and keys[c.SDL_SCANCODE_SPACE];
        input.crouch = held and (keys[c.SDL_SCANCODE_LCTRL] or keys[c.SDL_SCANCODE_C]);
        input.reload = held and keys[c.SDL_SCANCODE_R];
        input.fire = held and c.SDL_GetMouseState(null, null) & 1 != 0;
        input.use = held and c.SDL_GetMouseState(null, null) & 4 != 0;
        for (0..9) |i| if (keys[@as(usize, c.SDL_SCANCODE_1) + i]) {
            input.pick = @floatFromInt(i);
        };

        if (shaders.read(gpa, io) catch null) |new| {
            defer gpa.free(new);
            r.setShaders(new) catch |err| std.log.err("the new shaders do not work ({t}), keeping the old ones", .{err});
        }
        const time = net.now(io);
        const dt = seconds(time - last);
        last = time;
        p.advance(input, dt);
        if (p.client.state == .refused or p.client.state == .lost) return error.NoConnection;
        try p.draw(&r, null, seconds(time - began));

        frames += 1;
        if (time - title_at > std.time.ns_per_s) {
            var text: [160]u8 = undefined;
            const t = try std.fmt.bufPrintSentinel(&text, "kengi   {d:.0} fps   GPU {d:.2} ms   {s}", .{
                @as(f32, @floatFromInt(frames)) / seconds(time - title_at),
                r.gpu_ms,
                std.mem.sliceTo(&r.gpu.name, 0),
            }, 0);
            _ = c.SDL_SetWindowTitle(window, t.ptr);
            title_at = time;
            frames = 0;
        }
    }
}

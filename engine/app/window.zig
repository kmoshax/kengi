//! Playing in a window, with the keyboard and the mouse.
const std = @import("std");
const net = @import("network");
const Renderer = @import("renderer").Renderer;
const c = @import("vulkan").c;
const Hands = @import("hands.zig").Hands;
const Options = @import("options.zig").Options;
const Player = @import("player.zig").Player;
const Shaders = @import("picture.zig").Shaders;
const startRenderer = @import("picture.zig").startRenderer;
const seconds = @import("time.zig").seconds;

pub fn play(gpa: std.mem.Allocator, io: std.Io, options: Options) !void {
    if (!c.SDL_Init(c.SDL_INIT_VIDEO)) return error.NoWindow;
    defer c.SDL_Quit();
    const window = try openWindow(options);
    defer c.SDL_DestroyWindow(window);

    var shaders: Shaders = .{ .path = options.shaders };
    var renderer = try startRenderer(gpa, io, options, &shaders, window);
    defer renderer.deinit();
    var player: Player = undefined;
    try player.start(gpa, io, options);
    defer player.end();

    var hands: Hands = .{ .window = window };
    hands.hold(true);
    var title: Title = .{ .window = window };
    const began = net.now(io);
    var last = began;
    defer std.debug.print("{d} pictures in {d:.0} s\n", .{ renderer.count, seconds(last - began) });

    while (true) {
        const shared = player.host.shared;
        switch (hands.read(shared.buttons[0..shared.button_count])) {
            .play => {},
            .resized => if (renderer.window) |*shown| {
                shown.old = true;
            },
            .leave => return,
        }
        takeNewShaders(gpa, io, &shaders, &renderer);

        const time = net.now(io);
        player.advance(hands.input, seconds(time - last));
        last = time;
        if (player.client.state == .refused or player.client.state == .lost) return error.NoConnection;
        try player.draw(&renderer, null, seconds(time - began));
        try title.count(&renderer, time);
    }
}

fn openWindow(options: Options) !*c.SDL_Window {
    const flags = c.SDL_WINDOW_VULKAN | c.SDL_WINDOW_RESIZABLE | c.SDL_WINDOW_HIGH_PIXEL_DENSITY;
    return c.SDL_CreateWindow("kengi", @intCast(options.width), @intCast(options.height), flags) orelse error.NoWindow;
}

fn takeNewShaders(gpa: std.mem.Allocator, io: std.Io, shaders: *Shaders, renderer: *Renderer) void {
    const code = (shaders.read(gpa, io) catch return) orelse return;
    defer gpa.free(code);
    renderer.setShaders(code) catch |reason| std.log.err("the new shaders do not work ({t}), keeping the old ones", .{reason});
}

/// Shows in the title how fast it runs, once a second.
const Title = struct {
    window: *c.SDL_Window,
    since: i96 = 0,
    pictures: u32 = 0,

    fn count(self: *Title, renderer: *const Renderer, time: i96) !void {
        self.pictures += 1;
        if (time - self.since <= std.time.ns_per_s) return;

        var text: [320]u8 = undefined;
        const line = try std.fmt.bufPrintSentinel(&text, "kengi   {d:.0} fps   GPU {d:.2} ms   {s}", .{
            @as(f32, @floatFromInt(self.pictures)) / seconds(time - self.since),
            renderer.times.total,
            std.mem.sliceTo(&renderer.gpu.name, 0),
        }, 0);
        _ = c.SDL_SetWindowTitle(self.window, line.ptr);
        self.since = time;
        self.pictures = 0;
    }
};

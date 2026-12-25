//! Playing in a window, with the keyboard and the mouse.
const std = @import("std");
const net = @import("network");
const Renderer = @import("renderer").Renderer;
const c = @import("vulkan").c;
const Speakers = @import("speakers.zig").Speakers;
const Hands = @import("hands.zig").Hands;
const Hearing = @import("hearing.zig").Hearing;
const Options = @import("options.zig").Options;
const Player = @import("player.zig").Player;
const startRenderer = @import("picture.zig").startRenderer;
const seconds = @import("time.zig").seconds;

pub fn play(gpa: std.mem.Allocator, io: std.Io, options: Options) !void {
    if (!c.SDL_Init(c.SDL_INIT_VIDEO)) return error.NoWindow;
    defer c.SDL_Quit();
    const window = try openWindow(options);
    defer c.SDL_DestroyWindow(window);

    var renderer = try startRenderer(gpa, io, options, window);
    defer renderer.deinit();
    var player: Player = undefined;
    try player.start(gpa, .{ .io = io }, options);
    defer player.end();
    try renderer.waitForPipelines(player.host.shared);

    const hearing = try gpa.create(Hearing);
    defer gpa.destroy(hearing);
    try hearing.start(gpa, .{ .io = io }, player.host.shared, options.sounds);
    defer hearing.end();
    try hearing.workBeside();
    const speakers: ?Speakers = .open(hearing);
    defer if (speakers) |opened| opened.close();

    var hands: Hands = .{ .window = window };
    hands.hold(true);
    var title: Title = .{ .window = window };
    const began = net.realNow(io);
    var last = began;
    defer std.debug.print("{d} pictures in {d:.0} s\n", .{ renderer.count, seconds(last - began) });

    while (true) {
        const ready = try renderer.wait();
        switch (hands.read()) {
            .play => {},
            .resized => if (renderer.window) |*shown| {
                shown.old = true;
            },
            .leave => return,
        }

        const time = net.realNow(io);
        player.advance(hands.input, seconds(time - last));
        hands.view = player.host.shared.camera.view;
        last = time;
        if (player.client.state == .refused or player.client.state == .lost) return error.NoConnection;
        hearing.show(player.host.shared.camera);

        const nobody_looks = ready == null;
        if (nobody_looks) {
            try std.Io.sleep(io, .fromMilliseconds(10), .awake);
            continue;
        }
        try player.draw(&renderer, ready.?, null, seconds(time - began));
        try title.count(&renderer, time);
    }
}

fn openWindow(options: Options) !*c.SDL_Window {
    const flags = c.SDL_WINDOW_VULKAN | c.SDL_WINDOW_RESIZABLE | c.SDL_WINDOW_HIGH_PIXEL_DENSITY;
    return c.SDL_CreateWindow("kengi", @intCast(options.width), @intCast(options.height), flags) orelse error.NoWindow;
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

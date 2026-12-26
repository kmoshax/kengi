//! Playing in a window, with the keyboard, the mouse or a gamepad.
const std = @import("std");
const net = @import("network");
const Renderer = @import("renderer").Renderer;
const c = @import("vulkan").c;
const Speakers = @import("speakers.zig").Speakers;
const Home = @import("home.zig").Home;
const Hands = @import("hands.zig").Hands;
const Hearing = @import("hearing.zig").Hearing;
const Options = @import("options.zig").Options;
const Player = @import("player.zig").Player;
const Beginning = @import("start.zig").Beginning;
const Files = @import("files.zig").Files;
const Match = @import("match.zig").Match;
const Start = @import("start.zig").Start;
const startRenderer = @import("picture.zig").startRenderer;
const seconds = @import("time.zig").seconds;

/// `files` have not been read yet. Without a `match` it runs on another computer.
pub fn play(gpa: std.mem.Allocator, io: std.Io, options: *Options, files: *Files, match: ?*Match, home_folder: ?Home, began: i96) !void {
    var home = home_folder;
    // The desktop knows the window by it.
    _ = c.SDL_SetAppMetadata(options.title(), null, options.title());
    if (!c.SDL_Init(c.SDL_INIT_VIDEO | c.SDL_INIT_GAMEPAD)) return error.NoWindow;
    defer c.SDL_Quit();
    const window = try openWindow(options.*);
    defer c.SDL_DestroyWindow(window);

    var renderer = try startRenderer(gpa, io, options.*, window);
    defer renderer.deinit();
    var player: Player = undefined;
    const hearing = try gpa.create(Hearing);
    defer gpa.destroy(hearing);
    var start: Start = .{
        .gpa = gpa,
        .clock = .{ .io = io },
        .options = options,
        .files = files,
        .renderer = &renderer,
        .player = &player,
        .hearing = hearing,
        .match = match,
    };
    try start.begin();
    defer start.end();
    var speakers: ?Speakers = null;
    defer if (speakers) |opened| opened.close();

    var hands: Hands = .{ .window = window };
    hands.play(true);
    var title: Title = .{ .window = window, .name = options.title() };
    var beginning: Beginning = .{ .began = began };
    var last = began;
    defer std.debug.print("{d} pictures in {d:.0} s\n", .{ renderer.count, seconds(last - began) });

    while (true) {
        const ready = try renderer.wait();
        const time = net.realNow(io);
        const dt = seconds(time - last);
        last = time;
        switch (hands.read(dt)) {
            .play => {},
            .resized => if (renderer.window) |*shown| {
                shown.old = true;
            },
            .leave => return,
        }

        if (start.step != .done) {
            try start.goOn();
            if (start.step == .done) {
                try hearing.workBeside();
                if (speakers == null) speakers = .open(hearing);
                try beginning.tell();
                beginning = .{ .began = time };
            }
        }

        if (player.nextLevel()) |level| {
            hearing.rest();
            try start.follow(level);
        }

        const plays = start.step == .done;
        if (start.hasGame()) player.advance(if (plays) hands.input else .{}, dt);
        if (player.hasLost()) return error.NoConnection;
        if (plays) {
            const shared = player.host.shared;
            if (shared.wishes.leaves) return;
            hands.speed = shared.wishes.mouse_speed;
            hands.escape_is_taken = shared.asked_keys.has(.escape);
            hands.follow(shared.mouse, shared.camera.view);
            if (speakers) |*opened| opened.follow(shared.wishes.volume);
            if (home) |*kept| kept.keep(&shared.settings) catch |reason| std.log.err("what was chosen cannot be kept: {t}", .{reason});
            hearing.show(player.host.shared.camera);
        }

        const nobody_looks = ready == null;
        if (nobody_looks) {
            try std.Io.sleep(io, .fromMilliseconds(10), .awake);
            continue;
        }
        if (start.hasGame()) try player.draw(&renderer, ready.?, null, seconds(time - began)) else try renderer.drawNothing(ready.?);
        if (!plays) beginning.sawPicture(net.realNow(io), !start.hasSomethingToShow());
        try title.count(&renderer, time);
    }
}

fn openWindow(options: Options) !*c.SDL_Window {
    const flags = c.SDL_WINDOW_VULKAN | c.SDL_WINDOW_RESIZABLE | c.SDL_WINDOW_HIGH_PIXEL_DENSITY;
    return c.SDL_CreateWindow(options.title(), @intCast(options.width), @intCast(options.height), flags) orelse error.NoWindow;
}

/// Shows in the title how fast it runs, once a second.
const Title = struct {
    window: *c.SDL_Window,
    name: [:0]const u8,
    since: i96 = 0,
    pictures: u32 = 0,

    fn count(self: *Title, renderer: *const Renderer, time: i96) !void {
        self.pictures += 1;
        if (time - self.since <= std.time.ns_per_s) return;

        var text: [320]u8 = undefined;
        const line = try std.fmt.bufPrintSentinel(&text, "{s}   {d:.0} fps   GPU {d:.2} ms   {s}", .{
            self.name,
            @as(f32, @floatFromInt(self.pictures)) / seconds(time - self.since),
            renderer.times.total,
            std.mem.sliceTo(&renderer.gpu.name, 0),
        }, 0);
        _ = c.SDL_SetWindowTitle(self.window, line.ptr);
        self.since = time;
        self.pictures = 0;
    }
};

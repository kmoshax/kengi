//! Playing in a window, with the keyboard, the mouse or a gamepad.
const std = @import("std");
const net = @import("network");
const Renderer = @import("renderer").Renderer;
const c = @import("vulkan").c;
const Speakers = @import("speakers.zig").Speakers;
const Hands = @import("hands.zig").Hands;
const client = @import("client");
const Hearing = client.Hearing;
const Home = client.Home;
const Matches = @import("matches.zig").Matches;
const Rehearsal = @import("rehearsal.zig").Rehearsal;
const Options = client.Options;
const Player = client.Player;
const seconds = client.seconds;

/// The match that the window begins with.
pub const First = union(enum) {
    elsewhere: net.Address,
    usual,
    /// What a menu of the game asks for.
    asked,
};

/// `files` have not been read yet. `command` starts a server on this computer.
pub fn play(
    gpa: std.mem.Allocator,
    io: std.Io,
    options: *Options,
    files: *client.Files,
    first: First,
    command: []const []const u8,
    planned: Rehearsal,
    home_folder: ?Home,
    began: i96,
) !void {
    var home = home_folder;
    var rehearsal = planned;
    // The desktop knows the window by it.
    _ = c.SDL_SetAppMetadata(options.title(), null, options.title());
    if (!c.SDL_Init(c.SDL_INIT_VIDEO | c.SDL_INIT_GAMEPAD)) return error.NoWindow;
    defer c.SDL_Quit();
    const window = try openWindow(options.*);
    defer c.SDL_DestroyWindow(window);

    var renderer = try client.startRenderer(gpa, io, options.*, window);
    defer renderer.deinit();
    var player: Player = undefined;
    const hearing = try gpa.create(Hearing);
    defer gpa.destroy(hearing);
    var start: client.Start = .{
        .gpa = gpa,
        .clock = .{ .io = io },
        .options = options,
        .files = files,
        .renderer = &renderer,
        .player = &player,
        .hearing = hearing,
        .has_match = first != .asked,
        .knows_match = first != .asked,
    };
    var matches: Matches = .{ .gpa = gpa, .io = io, .options = options, .start = &start, .hearing = hearing, .command = command };
    defer matches.end();
    switch (first) {
        .elsewhere => |server| start.server = server,
        .usual => try matches.startUsual(),
        .asked => {},
    }
    try start.begin();
    defer start.end();
    var speakers: ?Speakers = null;
    defer if (speakers) |opened| opened.close();

    var hands: Hands = .{ .window = window };
    hands.play(true);
    var title: Title = .{ .window = window, .name = options.title() };
    var beginning: client.Beginning = .{ .began = began };
    var last = began;
    defer std.debug.print("{d} pictures in {d:.0} s, the last one in {d:.1} ms with {d:.0} % of the pixels in a row on {s}\n", .{
        renderer.count,
        seconds(last - began),
        renderer.times.total,
        renderer.shareOfRow() * 100,
        renderer.gpu.nameOf(),
    });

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
        if (rehearsal.isThere()) rehearsal.act(seconds(time - began), &hands.input);

        if (start.step != .done) {
            try start.goOn();
            if (start.step == .done) {
                try hearing.workBeside();
                if (speakers == null) speakers = .open(hearing);
                try beginning.tell();
            }
        }

        if (start.hasGame()) {
            player.advance(hands.input, dt);
            try matches.follow();
            const shared = player.host.shared;
            if (shared.wishes.ends_program) return;
            hands.speed = shared.wishes.mouse_speed;
            hands.escape_is_taken = shared.asked_keys.has(.escape);
            hands.follow(shared.mouse, shared.camera.view);
            if (shared.wishes.turns_hands) hands.look(shared.wishes.look[0], shared.wishes.look[1]);
            if (speakers) |*opened| opened.follow(shared.wishes.volume);
            if (home) |*kept| kept.keep(&shared.settings) catch |reason| std.log.err("what was chosen cannot be kept: {t}", .{reason});
        }
        const plays = start.step == .done;
        if (plays) hearing.show(player.host.shared.camera);

        const nobody_looks = ready == null;
        if (nobody_looks) {
            try std.Io.sleep(io, .fromMilliseconds(10), .awake);
            continue;
        }
        if (start.hasGame()) try player.draw(&renderer, ready.?, null, seconds(time - began)) else try renderer.drawNothing(ready.?);
        if (plays) {
            beginning = .{ .began = time };
        } else beginning.sawPicture(net.realNow(io), !start.hasSomethingToShow());
        if (try rehearsal.look(gpa, io, seconds(time - began), &renderer)) return;
        try title.count(&renderer, time);
    }
}

fn openWindow(options: Options) !*c.SDL_Window {
    const flags = c.SDL_WINDOW_VULKAN | c.SDL_WINDOW_RESIZABLE | c.SDL_WINDOW_HIGH_PIXEL_DENSITY;
    return c.SDL_CreateWindow(options.title(), @intCast(options.size.width), @intCast(options.size.height), flags) orelse error.NoWindow;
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
        const line = try std.fmt.bufPrintSentinel(&text, "{s}   {d:.0} fps   GPU {d:.2} ms   {d:.0} %   {s}", .{
            self.name,
            @as(f32, @floatFromInt(self.pictures)) / seconds(time - self.since),
            renderer.times.total,
            renderer.shareOfRow() * 100,
            renderer.gpu.nameOf(),
        }, 0);
        _ = c.SDL_SetWindowTitle(self.window, line.ptr);
        self.since = time;
        self.pictures = 0;
    }
};

const std = @import("std");
const net = @import("network");
const Camera = @import("bridge").Camera;
const Host = @import("host").Host;
const Input = @import("input").Input;
const Ready = @import("renderer").Ready;
const Renderer = @import("renderer").Renderer;
const Options = @import("options.zig").Options;
const prepareScans = @import("scans.zig").prepareScans;

/// Someone who plays, here or on another computer: its own copy of the game, and its connection.
pub const Player = struct {
    host: Host,
    client: net.Client,
    /// Ticks of time that has passed and was not played yet, less than one.
    ahead: f32 = 0,
    /// Of the picture that is drawn, in pixels.
    size: [2]f32,

    /// It must stay where it is until `end`.
    pub fn start(self: *Player, gpa: std.mem.Allocator, clock: net.Clock, options: Options) !void {
        self.* = .{
            .host = try .init(gpa, clock.io, options.game, options.world),
            .client = undefined,
            .size = .{ @floatFromInt(options.width), @floatFromInt(options.height) },
        };
        errdefer self.host.deinit();
        self.host.shared.pieces.people.model_count = options.characterCount();
        options.lettering.tell(self.host.shared);
        options.album.tell(self.host.shared);
        try prepareScans(gpa, clock.io, options, self.host.shared);

        self.client = try .init(gpa, &self.host, clock, try .parse(options.address, options.port));
        options.makeWorse(&self.client.wire);
    }

    pub fn end(self: *Player) void {
        self.client.deinit();
        self.host.deinit();
    }

    /// Everything between two pictures. `dt` is real time in seconds.
    pub fn advance(self: *Player, input: Input, dt: f32) void {
        self.host.refresh();
        self.client.receive();
        self.ahead += @min(dt, 0.25) * net.rate * self.client.pace();
        while (self.ahead >= 1) : (self.ahead -= 1) self.client.tick(input);
        self.client.show(dt, self.ahead);
        self.host.shared.picture_dt = dt;
        self.host.shared.picture_size = self.size;
        self.host.call(.view);
    }

    pub fn draw(self: *Player, renderer: *Renderer, ready: Ready, eye: ?Camera, time: f32) !void {
        try renderer.draw(ready, eye orelse self.host.shared.camera, self.host.shared, time);
        self.size = .{ @floatFromInt(renderer.targets.width), @floatFromInt(renderer.targets.height) };
    }
};

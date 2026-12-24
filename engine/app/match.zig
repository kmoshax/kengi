//! The parts of a running match: a server on its own thread, a player, and the shaders that draw it.
const std = @import("std");
const net = @import("network");
const draw = @import("renderer");
const vulkan = @import("vulkan");
const memory = @import("bridge");
const Input = @import("input").Input;
const Host = @import("host").Host;
const Renderer = draw.Renderer;
const Options = @import("options.zig").Options;

/// A server on its own thread, so that drawing never slows it down.
pub const Match = struct {
    host: Host,
    server: net.Server,
    thread: std.Thread,
    over: std.atomic.Value(bool) = .init(false),
    slowest: i96 = 0,
    total: i96 = 0,

    pub fn start(m: *Match, gpa: std.mem.Allocator, io: std.Io, o: Options) !void {
        m.* = .{ .host = try .init(gpa, io, o.game, o.world, @intCast(o.models.len)), .server = undefined, .thread = undefined };
        m.host.shared.clock_from = o.clock;
        errdefer m.host.deinit();
        m.server = try .init(gpa, &m.host, o.port);
        o.spoil(&m.server.wire);
        m.server.addBots(o.bots);
        m.thread = try std.Thread.spawn(.{}, run, .{m});
    }
    pub fn end(m: *Match) void {
        m.over.store(true, .release);
        m.thread.join();
        m.server.deinit();
        m.host.deinit();
    }
    fn run(m: *Match) void {
        const io = m.host.io;
        var next = net.now(io);
        while (!m.over.load(.acquire)) {
            const from = net.now(io);
            if (from < next) {
                std.Io.sleep(io, .fromNanoseconds(next - from), .awake) catch return;
                continue;
            }
            // After a long stop, carry on from here instead of racing to catch up.
            if (from - next > std.time.ns_per_s) next = from;
            next += std.time.ns_per_s / net.rate;
            m.host.refresh();
            m.server.tick();
            const spent = net.now(io) - from;
            // The first second includes starting up.
            if (m.server.tick_count > net.rate) {
                m.slowest = @max(m.slowest, spent);
                m.total += spent;
            }
        }
    }
};

/// Compiled shaders, read again whenever the file changes.
pub const Shaders = struct {
    path: []const u8,
    changed: i96 = 0,
    pub fn read(s: *Shaders, gpa: std.mem.Allocator, io: std.Io) !?[]align(4) const u8 {
        const time = (try std.Io.Dir.cwd().statFile(io, s.path, .{})).mtime.nanoseconds;
        if (time == s.changed) return null;
        s.changed = time;
        const code = try std.Io.Dir.cwd().readFileAllocOptions(io, s.path, gpa, .unlimited, .@"4", null);
        // Half-written files are too short or have no header.
        if (code.len < 20 or code.len % 4 != 0 or std.mem.readInt(u32, code[0..4], .little) != 0x07230203) {
            gpa.free(code);
            s.changed = 0;
            return null;
        }
        return code;
    }
};

/// Without a window it only draws to images.
pub fn renderer(gpa: std.mem.Allocator, io: std.Io, o: Options, shaders: *Shaders, window: ?*vulkan.c.SDL_Window) !Renderer {
    const code = try shaders.read(gpa, io) orelse return error.NoShaders;
    defer gpa.free(code);
    return .init(gpa, .{
        .window = window,
        .gpu = o.gpu,
        .width = o.width,
        .height = o.height,
        .vsync = !o.fast,
        .models = o.models,
        .map = o.world,
    }, code);
}

/// Someone who plays, here or on another computer: its own copy of the game, and its connection.
pub const Player = struct {
    host: Host,
    client: net.Client,
    ahead: f32 = 0,

    pub fn start(p: *Player, gpa: std.mem.Allocator, io: std.Io, o: Options) !void {
        p.* = .{ .host = try .init(gpa, io, o.game, o.world, @intCast(o.models.len)), .client = undefined };
        p.host.shared.clock_from = o.clock;
        errdefer p.host.deinit();
        p.client = try .init(gpa, &p.host, try .parse(o.address, o.port));
        o.spoil(&p.client.wire);
    }
    pub fn end(p: *Player) void {
        p.client.deinit();
        p.host.deinit();
    }
    /// Everything between two pictures. `dt` is real time in seconds.
    pub fn advance(p: *Player, input: Input, dt: f32) void {
        p.host.refresh();
        p.client.receive();
        p.ahead += @min(dt, 0.25) * net.rate * p.client.pace();
        while (p.ahead >= 1) : (p.ahead -= 1) p.client.tick(input);
        p.client.show(dt, p.ahead);
        p.host.call(.view);
    }
    pub fn draw(p: *Player, r: *Renderer, eye: ?memory.Camera, time: f32) !void {
        const s = p.host.shared;
        try r.draw(eye orelse s.camera, s, time);
    }
};

pub fn seconds(ns: i96) f32 {
    return @floatCast(@as(f64, @floatFromInt(ns)) / 1e9);
}

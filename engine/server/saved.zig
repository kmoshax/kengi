//! A match in a file, to go on with it another day, also with a newer version of the game.
const std = @import("std");
const bridge = @import("bridge");
const net = @import("network");
const scene = @import("scene");
const Host = @import("host").Host;
const Beside = @import("crew").Beside;
const Plan = @import("plan").Plan;
const Server = @import("connections.zig").Server;

const File = scene.File(struct {
    about: About,
    fields: bridge.Field,
    world: i64,
    memory: u8,
    changes: u64,
});

const About = extern struct {
    tick: u32,
    seats: [bridge.max_players]net.Seat,
    level: bridge.File,
};

pub const Saved = struct {
    file: File,
    about: *const About,

    /// What the plan wants to go on with, in the level where that was. Nothing when it was never saved.
    pub fn find(gpa: std.mem.Allocator, io: std.Io, plan: *Plan) !?Saved {
        if (plan.save.len == 0) return null;
        const path = try fileOf(gpa, plan.*);
        defer gpa.free(path);
        const saved = read(gpa, io, path) catch |reason| {
            if (reason == error.FileNotFound) return null;
            std.log.err("cannot go on with {s}: {t}", .{ path, reason });
            return reason;
        };
        plan.map = saved.about.level.whole();
        plan.bots = 0;
        return saved;
    }

    pub fn read(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Saved {
        const file: File = try .read(gpa, io, path);
        errdefer file.free(gpa);
        const abouts = file.list(.about);
        if (abouts.len != 1) return error.BrokenFile;
        _ = try worldIn(file);
        return .{ .file = file, .about = &abouts[0] };
    }

    pub fn free(self: Saved, gpa: std.mem.Allocator) void {
        self.file.free(gpa);
    }

    /// Puts a match that has just begun into this one. Whoever played finds their place again when they come.
    pub fn begin(self: Saved, server: *Server) !void {
        server.goOn(self.about.tick, &self.about.seats, .{});
        try server.host.goOnWith(try self.world());
    }

    pub fn world(self: Saved) !Host.World {
        return worldIn(self.file);
    }
};

fn fileOf(gpa: std.mem.Allocator, plan: Plan) ![]const u8 {
    return std.fmt.allocPrint(gpa, "{s}/saved/{s}.kengi", .{ plan.home, plan.save });
}

/// What any file holds that has these four sections of a world.
pub fn worldIn(file: anytype) !Host.World {
    const found: Host.World = .{
        .fields = file.list(.fields),
        .numbers = file.list(.world),
        .memory = file.list(.memory),
        .changes = @ptrCast(file.list(.changes)),
    };
    const fits = found.fields.len <= bridge.rows.max_columns and found.numbers.len <= bridge.rows.max_numbers and
        found.memory.len <= bridge.max_memory and found.changes.len <= bridge.most_changes;
    return if (fits) found else error.BrokenFile;
}

/// Writes a match down again and again, so that little of it is lost whatever happens to the computer.
pub const Saver = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
    bytes: std.Io.Writer.Allocating,
    writing: Beside(Saver, void, write) = .{},

    const every = 20 * net.rate;

    pub fn init(gpa: std.mem.Allocator, io: std.Io, plan: Plan) !Saver {
        return to(gpa, io, try fileOf(gpa, plan));
    }

    /// The path is freed at the end. Its folder may not be there yet.
    pub fn to(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Saver {
        errdefer gpa.free(path);
        try std.Io.Dir.cwd().createDirPath(io, std.fs.path.dirname(path) orelse ".");
        return .{ .gpa = gpa, .io = io, .path = path, .bytes = .init(gpa) };
    }

    /// After each tick. The file is written beside the match, which never waits for the disk.
    pub fn follow(self: *Saver, server: *const Server) !void {
        if (server.tick_count % every != 0) return;
        if (self.writing.isRunning()) try self.writing.take() orelse return;
        try self.take(server);
        try self.writing.start(self);
    }

    pub fn end(self: *Saver, server: *const Server) !void {
        defer self.gpa.free(self.path);
        defer self.bytes.deinit();
        _ = try self.writing.wait();
        try self.take(server);
        try self.write();
    }

    fn take(self: *Saver, server: *const Server) !void {
        var making: scene.Making(File) = .{ .gpa = self.gpa };
        defer making.deinit();
        var about: About = .{ .tick = server.tick_count, .seats = undefined, .level = server.host.shared.level };
        for (&about.seats, 0..) |*seat, slot| seat.* = server.seatOf(slot);
        const world = server.host.world();
        _ = try making.add(.about, about);
        try making.addAll(.fields, world.fields);
        try making.addAll(.world, world.numbers);
        try making.addAll(.memory, world.memory);
        try making.addAll(.changes, @ptrCast(world.changes));

        self.bytes.clearRetainingCapacity();
        try making.write(&self.bytes.writer);
    }

    /// The old file stays until the new one is whole.
    fn write(self: *Saver) !void {
        var name: [1024]u8 = undefined;
        const unfinished = try std.fmt.bufPrint(&name, "{s}.new", .{self.path});
        const here = std.Io.Dir.cwd();
        try here.writeFile(self.io, .{ .sub_path = unfinished, .data = self.bytes.written() });
        try here.rename(unfinished, here, self.path, self.io);
    }
};

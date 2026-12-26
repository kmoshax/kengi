//! Materials that were scanned from real ones, and pictures that are painted over them. Each is a folder of pictures, and
//! `making.zig` knows their names. What the GPU needs of them is made once, kept in a file, and made again when a picture changes.
const std = @import("std");
const making = @import("making.zig");
const files = @import("packed.zig");

pub const Packed = files.Packed;
pub const Head = files.Head;
pub const Part = files.Part;
pub const Name = files.Name;
pub const Order = files.Order;
pub const textOf = files.textOf;
pub const pack = making.pack;

pub const Shelf = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    /// Where the scans are, and where what was made of them is kept.
    pictures: []const u8,
    made: []const u8,

    /// Makes what is missing or older than its pictures, also the scans that lie under painted ones. Large ones are rough until somebody
    /// calls `finish`. A mistake is told with its file.
    pub fn prepare(self: *const Shelf, names: []const []const u8) !void {
        try self.prepareAll(names);

        const heads = try self.gpa.alloc(Head, names.len);
        defer self.gpa.free(heads);
        var under: std.ArrayList([]const u8) = .empty;
        defer under.deinit(self.gpa);
        for (names, heads) |name, *head| {
            head.* = self.headOf(name) orelse return error.OutdatedFile;
            for ([_]*const Name{ &head.over, &head.second }) |other| {
                if (other[0] != 0 and !isAmong(under.items, textOf(other))) try under.append(self.gpa, textOf(other));
            }
        }
        if (under.items.len == 0) return;

        try self.prepareAll(under.items);
        for (under.items) |name| {
            const head = self.headOf(name) orelse return error.OutdatedFile;
            if (!head.isPainted()) continue;
            std.log.err("{s} lies under a painted picture, but is painted itself", .{name});
            return error.PaintedOverPainted;
        }
    }

    /// Makes the levels that are still missing.
    pub fn finish(self: *const Shelf, name: []const u8) !void {
        _ = try self.makeOne(name, .whole);
    }

    fn isAmong(names: []const []const u8, wanted: []const u8) bool {
        for (names) |name| if (std.mem.eql(u8, name, wanted)) return true;
        return false;
    }

    /// All at the same time.
    fn prepareAll(self: *const Shelf, names: []const []const u8) !void {
        const began = self.now();
        try std.Io.Dir.cwd().createDirPath(self.io, self.made);

        const results = try self.gpa.alloc(anyerror!bool, names.len);
        defer self.gpa.free(results);
        var group: std.Io.Group = .init;
        defer group.cancel(self.io);
        for (names, results) |name, *result| group.async(self.io, prepareInto, .{ self, name, result });
        try group.await(self.io);

        var count: u32 = 0;
        for (results) |result| count += @intFromBool(try result);
        if (count == 0) return;
        const seconds = @as(f64, @floatFromInt(self.now() - began)) / 1e9;
        std.debug.print("{d} scanned material{s} made ready in {d:.1} s, which is needed only once\n", .{ count, if (count == 1) "" else "s", seconds });
    }

    fn now(self: *const Shelf) i96 {
        return std.Io.Clock.awake.now(self.io).nanoseconds;
    }

    fn prepareInto(self: *const Shelf, name: []const u8, result: *anyerror!bool) void {
        result.* = self.makeOne(name, .rough);
    }

    /// Whether there was something to do.
    fn makeOne(self: *const Shelf, name: []const u8, care: making.Care) !bool {
        const stamp = self.stampOf(name) orelse {
            std.log.err("there is no scanned material {s} in {s}", .{ name, self.pictures });
            return error.NoSuchScan;
        };
        var place: Path = undefined;
        const path = try self.madePath(&place, name);
        if (Packed.readHead(self.io, path)) |head| {
            const is_enough = care == .rough or head.missing == 0;
            if (head.stamp == stamp and is_enough) return false;
        }

        var folder: Path = undefined;
        const bytes = try making.make(self.gpa, self.io, try std.fmt.bufPrint(&folder, "{s}/{s}", .{ self.pictures, name }), stamp, care);
        defer self.gpa.free(bytes);

        // Whoever reads it at the same time finds the old one or the new one, and never a half.
        var other: Path = undefined;
        const beside = try std.fmt.bufPrint(&other, "{s}.{d}", .{ path, std.Thread.getCurrentId() });
        const here = std.Io.Dir.cwd();
        try here.writeFile(self.io, .{ .sub_path = beside, .data = bytes });
        try here.rename(beside, here, path, self.io);
        return true;
    }

    /// Another one whenever a picture changes. Nothing when there is no such scan.
    pub fn stampOf(self: *const Shelf, name: []const u8) ?u64 {
        var folder: Path = undefined;
        return making.stampOf(self.io, std.fmt.bufPrint(&folder, "{s}/{s}", .{ self.pictures, name }) catch return null);
    }

    /// Whether there is nothing in some places of it. Its pictures say so, before anything was made.
    pub fn hasHoles(self: *const Shelf, name: []const u8) bool {
        var folder: Path = undefined;
        return making.has(self.io, std.fmt.bufPrint(&folder, "{s}/{s}", .{ self.pictures, name }) catch return false, .cover);
    }

    /// Nothing before it was made.
    pub fn headOf(self: *const Shelf, name: []const u8) ?Head {
        var place: Path = undefined;
        return Packed.readHead(self.io, self.madePath(&place, name) catch return null);
    }

    /// The caller frees it.
    pub fn read(self: *const Shelf, name: []const u8) !Packed {
        var place: Path = undefined;
        return .read(self.gpa, self.io, try self.madePath(&place, name));
    }

    const Path = [1024]u8;

    fn madePath(self: *const Shelf, out: *Path, name: []const u8) ![]const u8 {
        return std.fmt.bufPrint(out, "{s}/{s}.scan", .{ self.made, name });
    }
};

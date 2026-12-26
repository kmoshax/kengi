//! What took long to make, kept in files for the next time. All programs of this computer share one folder, so what one of them has made,
//! no other has to make again.
//!
//! A file is only an answer that somebody has worked out before. When it is missing, broken or cannot be written, whoever asks works it
//! out again, and nobody has to hear about that.
const std = @import("std");
const flat = @import("flat.zig");
const Dir = std.Io.Dir;

pub const KeyOf = @import("key.zig").KeyOf;
pub const hashOf = @import("key.zig").hashOf;

/// After so long without use a file goes, however much room there is.
const longest_unused = 14 * std.time.ns_per_day;

const Name = [64]u8;
const whole_name = "{x:0>16}{s}";

pub const Kept = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    /// Empty when nothing is kept.
    folder: []const u8,
    /// Files with another ending are somebody else's.
    ending: []const u8 = ".kept",
    /// Of all files with this ending together, in bytes.
    most: u64 = 300 << 20,

    /// Everything in it lives in `arena`.
    pub fn read(self: Kept, comptime Thing: type, arena: std.mem.Allocator, key: KeyOf(Thing)) ?Thing {
        if (self.folder.len == 0) return null;
        var folder = Dir.cwd().openDir(self.io, self.folder, .{}) catch return null;
        defer folder.close(self.io);

        var text: Name = undefined;
        const name = std.fmt.bufPrint(&text, whole_name, .{ key.hash, self.ending }) catch return null;
        const file = folder.readFileAllocOptions(self.io, name, arena, .unlimited, flat.alignment, null) catch return null;
        const thing = flat.read(Thing, file) orelse {
            arena.free(file);
            return null;
        };
        // Those that nobody has used for the longest time go first.
        folder.setTimestampsNow(self.io, name, .{}) catch {};
        return thing;
    }

    pub fn write(self: Kept, comptime Thing: type, key: KeyOf(Thing), thing: *const Thing) void {
        if (self.folder.len == 0) return;
        self.writeFile(Thing, key, thing) catch {};
    }

    fn writeFile(self: Kept, comptime Thing: type, key: KeyOf(Thing), thing: *const Thing) !void {
        const file = try flat.write(Thing, self.gpa, thing);
        defer self.gpa.free(file);
        var folder = try Dir.cwd().createDirPathOpen(self.io, self.folder, .{ .open_options = .{ .iterate = true } });
        defer folder.close(self.io);

        // Whoever reads at the same time finds a whole file or none, also when several write the same one.
        var text: Name = undefined;
        const name = try std.fmt.bufPrint(&text, whole_name, .{ key.hash, self.ending });
        var other: Name = undefined;
        const beside = try std.fmt.bufPrint(&other, "{x:0>16}-{d}{s}", .{ key.hash, std.Thread.getCurrentId(), self.ending });
        errdefer folder.deleteFile(self.io, beside) catch {};
        try folder.writeFile(self.io, .{ .sub_path = beside, .data = file });
        try folder.rename(beside, folder, name, self.io);

        try self.tidy(folder);
    }

    const File = struct {
        name: []const u8,
        size: u64,
        used: i96,

        fn isNewer(_: void, a: File, b: File) bool {
            return a.used > b.used;
        }
    };

    fn tidy(self: Kept, folder: Dir) !void {
        var scratch: std.heap.ArenaAllocator = .init(self.gpa);
        defer scratch.deinit();
        const files = try self.list(scratch.allocator(), folder);
        std.mem.sort(File, files, {}, File.isNewer);

        const now = std.Io.Clock.real.now(self.io).nanoseconds;
        var sum: u64 = 0;
        for (files) |file| {
            sum += file.size;
            if (sum <= self.most and now - file.used < longest_unused) continue;
            folder.deleteFile(self.io, file.name) catch {};
        }
    }

    fn list(self: Kept, arena: std.mem.Allocator, folder: Dir) ![]File {
        var files: std.ArrayList(File) = .empty;
        var entries = folder.iterate();
        while (try entries.next(self.io)) |entry| {
            if (!std.mem.endsWith(u8, entry.name, self.ending)) continue;
            // Somebody else may be tidying too.
            const about = folder.statFile(self.io, entry.name, .{}) catch continue;
            try files.append(arena, .{ .name = try arena.dupe(u8, entry.name), .size = about.size, .used = about.mtime.nanoseconds });
        }
        return files.items;
    }
};

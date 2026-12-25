//! Several checks may run at the same time on one computer. While one of them measures how long its pictures take, the others wait.
const std = @import("std");
const File = std.Io.File;

pub const Card = struct {
    io: std.Io,
    /// Whoever wants to measure closes the door first, so that the card becomes free although many others draw.
    door: File,
    card: File,

    /// Those who name the same folder take turns on each graphics card. Without a folder nobody waits for anybody.
    pub fn open(io: std.Io, folder: []const u8, gpu: []const u8) !?Card {
        if (folder.len == 0) return null;
        try std.Io.Dir.cwd().createDirPath(io, folder);

        const door = try openLock(io, folder, gpu, "door");
        errdefer door.close(io);
        return .{ .io = io, .door = door, .card = try openLock(io, folder, gpu, "card") };
    }

    pub fn close(self: Card) void {
        self.door.close(self.io);
        self.card.close(self.io);
    }

    /// For one picture whose time nobody measures.
    pub fn share(self: Card) !void {
        try self.door.lock(self.io, .shared);
        defer self.door.unlock(self.io);
        try self.card.lock(self.io, .shared);
    }

    /// Waits until all others have finished their pictures.
    pub fn takeAlone(self: Card) !void {
        try self.door.lock(self.io, .exclusive);
        errdefer self.door.unlock(self.io);
        try self.card.lock(self.io, .exclusive);
    }

    pub fn leave(self: Card) void {
        self.card.unlock(self.io);
    }

    pub fn leaveAlone(self: Card) void {
        self.card.unlock(self.io);
        self.door.unlock(self.io);
    }
};

fn openLock(io: std.Io, folder: []const u8, gpu: []const u8, what: []const u8) !File {
    var text: [1024]u8 = undefined;
    const path = try std.fmt.bufPrint(&text, "{s}/{s} {s}", .{ folder, gpu, what });
    std.mem.replaceScalar(u8, path[folder.len + 1 ..], '/', '-');
    return std.Io.Dir.cwd().createFile(io, path, .{ .truncate = false });
}

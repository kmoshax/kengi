//! What a game program works out when a match begins and never changes, such as its ground, kept in a file beside the program. Whoever
//! runs the same program again, or beside the first, reads it in a moment.
const std = @import("std");
const bridge = @import("bridge");
const Shared = bridge.Shared;
const Shares = @FieldType(Shared, "pieces");
const Dir = std.Io.Dir;

/// Before each part of the memory in the file.
const Part = extern struct { offset: u64, length: u64 };

const most_bytes = 512 << 20;

pub const Kept = struct {
    path: []const u8,
    /// Of the whole program. When a single byte of it is different, it may work out something else.
    program: u64,
    is_known: bool = false,

    /// Gives the game what a program just like it has worked out before, if there is any.
    pub fn read(gpa: std.mem.Allocator, io: std.Io, program: []const u8, shared: *Shared) !Kept {
        const code = try Dir.cwd().readFileAlloc(io, program, gpa, .limited(most_bytes));
        defer gpa.free(code);
        var self: Kept = .{ .path = try std.fmt.allocPrint(gpa, "{s}.kept", .{program}), .program = std.hash.Wyhash.hash(0, code) };

        const bytes = Dir.cwd().readFileAlloc(io, self.path, gpa, .limited(most_bytes)) catch return self;
        defer gpa.free(bytes);
        self.is_known = self.give(bytes, std.mem.asBytes(&shared.pieces));
        return self;
    }

    pub fn free(self: Kept, gpa: std.mem.Allocator) void {
        gpa.free(self.path);
    }

    /// False when it comes from another program.
    fn give(self: *const Kept, bytes: []const u8, memory: []u8) bool {
        var left = bytes;
        const program = take(&left, 8) orelse return false;
        if (std.mem.readInt(u64, program[0..8], .little) != self.program) return false;

        while (take(&left, @sizeOf(Part))) |head| {
            const part = std.mem.bytesToValue(Part, head);
            const content = take(&left, part.length) orelse return false;
            @memcpy(memory[part.offset..][0..part.length], content);
        }
        return true;
    }

    fn take(left: *[]const u8, count: usize) ?[]const u8 {
        if (left.len < count) return null;
        defer left.* = left.*[count..];
        return left.*[0..count];
    }

    /// Once the game has begun.
    pub fn save(self: *Kept, gpa: std.mem.Allocator, io: std.Io, shared: *Shared) !void {
        if (self.is_known) return;
        self.is_known = true;

        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(gpa);
        try out.appendSlice(gpa, std.mem.asBytes(&self.program));
        const first = @intFromPtr(&shared.pieces);
        inline for (comptime std.meta.fieldNames(Shares)) |name| {
            const share = &@field(shared.pieces, name);
            if (@hasDecl(@TypeOf(share.*), "lasting")) for (share.lasting()) |bytes| {
                // Of a piece that the game does not use. Nothing has no place either.
                if (bytes.len == 0) continue;
                const part: Part = .{ .offset = @intFromPtr(bytes.ptr) - first, .length = bytes.len };
                try out.appendSlice(gpa, std.mem.asBytes(&part));
                try out.appendSlice(gpa, bytes);
            };
        }

        // Whoever starts at the same time finds the old one or the new one, and never a half.
        const beside = try std.fmt.allocPrint(gpa, "{s}.{d}", .{ self.path, std.os.linux.getpid() });
        defer gpa.free(beside);
        try Dir.cwd().writeFile(io, .{ .sub_path = beside, .data = out.items });
        try Dir.cwd().rename(beside, Dir.cwd(), self.path, io);
    }
};

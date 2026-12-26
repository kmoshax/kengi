//! What a file was made of. Another one whenever anything of that changes.
const std = @import("std");
const hot = @import("hot");

/// `Thing` is what is in the file. When it lies in memory in another way than before, it has other files.
pub fn KeyOf(comptime Thing: type) type {
    const layout = "kept " ++ hot.layoutOf(@typeName(Thing), &.{Thing});

    return struct {
        hash: u64,

        const Self = @This();

        /// `version` changes with the code that makes it.
        pub fn of(version: u64) Self {
            return .{ .hash = hashOf(version, layout) };
        }

        /// Of a struct, every field for itself, because nobody knows what is between them.
        pub fn add(self: *Self, value: anytype) void {
            const Value = @TypeOf(value);
            switch (@typeInfo(Value)) {
                .@"struct" => |known| inline for (known.field_names) |name| self.add(@field(value, name)),
                .array => |known| if (known.child == u8) self.add(@as([]const u8, &value)) else for (value) |one| self.add(one),
                .pointer => {
                    self.add(value.len);
                    self.hash = hashOf(self.hash, value);
                },
                .int, .float, .bool, .@"enum" => self.hash = hashOf(self.hash, std.mem.asBytes(&value)),
                else => @compileError("nothing can be made of " ++ @typeName(Value)),
            }
        }
    };
}

pub const hashOf = hot.function("kept.hashOf", hashNow);

fn hashNow(before: u64, bytes: []const u8) u64 {
    return std.hash.Wyhash.hash(before, bytes);
}

const shaders = @import("shaders");
const Room = @import("room.zig").Room;
const Lamp = shaders.Lamp;

const most_lamps = 4096;

/// Everything that gives light in one picture. Each piece adds its own.
pub const Lamps = struct {
    list: Room.List(Lamp),
    count: u32 = 0,

    pub fn init(room: *Room) !Lamps {
        return .{ .list = room.take(Lamp, most_lamps) orelse return error.NoRoom };
    }

    /// Gives the number of the first of them.
    pub fn add(self: *Lamps, lamps: []const Lamp) !u32 {
        const first = self.count;
        if (first + lamps.len > most_lamps) return error.TooManyLamps;
        @memcpy(self.list.items[first..][0..lamps.len], lamps);
        self.count += @intCast(lamps.len);
        return first;
    }
};

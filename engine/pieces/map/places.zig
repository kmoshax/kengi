//! Everything that the map gives a name, for the game to find. A city has tens of thousands, and is asked many times in every tick.
const std = @import("std");
const scene = @import("scene");

const Place = scene.Place;
const V3 = @Vector(3, f32);

pub const most = 1 << 16;
const most_names = 64;
/// The ground is cut into squares with sides of so many metres. Several of them share a list when there are more squares than lists.
const side = 32.0;
const list_bits = 12;
const list_count = 1 << list_bits;
const none = std.math.maxInt(u32);

/// All with one name, by their numbers.
const Named = extern struct { name: [12]u8, first: u32, count: u32 };

pub const Places = extern struct {
    count: u32,
    /// In the order of the file.
    items: [most]Place,

    name_count: u32,
    names: [most_names]Named,
    /// Which items have a name, one name after the other.
    sorted: [most]u32,
    /// Which number each item has among those with its name.
    numbers: [most]u32,
    /// The first item in each list of squares, and the next one after each.
    heads: [list_count]u32,
    next: [most]u32,

    pub fn all(self: *const Places) []const Place {
        return self.items[0..self.count];
    }

    pub fn take(self: *Places, wanted: []const Place) error{MapTooBig}!void {
        if (wanted.len > most) return error.MapTooBig;
        @memcpy(self.items[0..wanted.len], wanted);
        self.count = @intCast(wanted.len);
        try self.sort();

        self.heads = @splat(none);
        for (self.all(), 0..) |*place, index| {
            const list = &self.heads[listOf(squareOf(place.position))];
            self.next[index] = list.*;
            list.* = @intCast(index);
        }
    }

    fn sort(self: *Places) error{MapTooBig}!void {
        self.name_count = 0;
        for (self.all()) |*place| {
            const named = self.find(place) orelse new: {
                if (self.name_count == most_names) return error.MapTooBig;
                self.name_count += 1;
                const named = &self.names[self.name_count - 1];
                named.* = .{ .name = place.name, .first = 0, .count = 0 };
                break :new named;
            };
            named.count += 1;
        }

        var first: u32 = 0;
        for (self.names[0..self.name_count]) |*named| {
            named.first = first;
            first += named.count;
            named.count = 0;
        }
        for (self.all(), 0..) |*place, index| {
            const named = self.find(place).?;
            self.sorted[named.first + named.count] = @intCast(index);
            self.numbers[index] = named.count;
            named.count += 1;
        }
    }

    fn find(self: *Places, place: *const Place) ?*Named {
        for (self.names[0..self.name_count]) |*named| if (std.mem.eql(u8, wordOf(&named.name), wordOf(&place.name))) return named;
        return null;
    }

    pub fn countOf(self: *const Places, name: []const u8) usize {
        return (self.known(name) orelse return 0).count;
    }

    /// After the last one comes the first again.
    pub fn numbered(self: *const Places, name: []const u8, number: i64) ?*const Place {
        const named = self.known(name) orelse return null;
        const wanted: usize = @intCast(@mod(number, named.count));
        return &self.items[self.sorted[named.first + wanted]];
    }

    fn known(self: *const Places, name: []const u8) ?*const Named {
        for (self.names[0..self.name_count]) |*named| if (std.mem.eql(u8, wordOf(&named.name), name)) return named;
        return null;
    }

    /// The numbers of those with this name that are nearer than `reach`, in no order.
    pub fn near(self: *const Places, name: []const u8, middle: V3, reach: f32) Near {
        const edge: V3 = @splat(reach);
        const first, const last = .{ squareOf(middle - edge), squareOf(middle + edge) };
        return .{ .places = self, .name = name, .middle = middle, .reach = reach, .first = first, .last = last, .square = first, .at = self.heads[listOf(first)] };
    }
};

const Near = struct {
    places: *const Places,
    name: []const u8,
    middle: V3,
    reach: f32,
    first: Square,
    last: Square,
    square: Square,
    at: u32,

    pub fn next(self: *Near) ?u32 {
        while (true) {
            while (self.at != none) {
                const index = self.at;
                self.at = self.places.next[index];
                if (self.holds(&self.places.items[index])) return self.places.numbers[index];
            }
            if (!self.goOn()) return null;
        }
    }

    /// Lists are shared, so a place counts only for its own square.
    fn holds(self: *const Near, place: *const Place) bool {
        const way = @as(V3, place.position) - self.middle;
        return @reduce(.And, squareOf(place.position) == self.square) and @reduce(.Add, way * way) < self.reach * self.reach and
            std.mem.eql(u8, wordOf(&place.name), self.name);
    }

    fn goOn(self: *Near) bool {
        self.square[0] += 1;
        if (self.square[0] > self.last[0]) self.square = .{ self.first[0], self.square[1] + 1 };
        if (self.square[1] > self.last[1]) return false;
        self.at = self.places.heads[listOf(self.square)];
        return true;
    }
};

const Square = @Vector(2, i32);

fn squareOf(place: V3) Square {
    return .{ @floor(place[0] / side), @floor(place[2] / side) };
}

fn listOf(square: Square) usize {
    const spread = @as(u32, @bitCast(square[0])) *% 0x9E3779B1 ^ @as(u32, @bitCast(square[1])) *% 0x85EBCA77;
    return spread >> 32 - list_bits;
}

fn wordOf(name: *const [12]u8) []const u8 {
    return std.mem.sliceTo(name, 0);
}

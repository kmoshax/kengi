//! Many who stand around in a world, and who of them is near a place or a way.
//!
//! The ground is cut into squares, and each square has a number that it may share with others. Whoever asks looks only at those who reach
//! into the squares around them. See the "spatial hashing" of Matthias Müller, "Ten Minute Physics" 11.
const std = @import("std");
const math = @import("math");
const rotation = math.rotation;
const splat = math.splat;
const V3 = math.V3;

/// How wide a square is, in metres.
const side = 4;
/// Whoever reaches into more squares stands in none, and is looked at every time.
const most_squares = 36;

/// Somebody, and the ball around their box.
pub const Member = extern struct {
    middle: [3]f32,
    half: [3]f32,
    /// Turns the world so that the box stands straight.
    back: [4]f32,
    radius: f32,

    pub fn of(middle: V3, size: V3, facing: rotation.Angles) Member {
        const half = size * splat(0.5);
        return .{ .middle = middle, .half = half, .back = rotation.back(rotation.ofAngles(facing)), .radius = math.length(half) };
    }

    /// 0 inside.
    fn distanceTo(self: *const Member, place: V3) f32 {
        const inside = rotation.turn(self.back, place - @as(V3, self.middle));
        return math.length(@max(@abs(inside) - @as(V3, self.half), splat(0)));
    }
};

pub const Crowd = extern struct {
    members: [*]const Member,
    count: u32,
    /// So much farther than where they are said to be somebody on a way is looked for.
    slack: f32,

    /// Whoever stands in the squares with the number `n`: `lists[firsts[n]..firsts[n + 1]]`.
    firsts: [*]u32,
    numbers: u32,
    lists: [*]u32,
    large: [*]u32,
    large_count: u32 = 0,

    /// The question in which each of them was looked at the last time, and what the last one found.
    looked_at: [*]u32,
    question: u32 = 0,
    found: [*]u32,
    found_count: u32 = 0,

    /// Nobody can be found until `gather`.
    pub fn init(arena: std.mem.Allocator, members: []const Member, slack: f32) !Crowd {
        const numbers = std.math.ceilPowerOfTwoAssert(u32, @intCast(@max(1, members.len * 2)));
        return .{
            .members = members.ptr,
            .count = @intCast(members.len),
            .slack = slack,
            .firsts = (try arena.alloc(u32, numbers + 1)).ptr,
            .numbers = numbers,
            .lists = (try arena.alloc(u32, members.len * most_squares)).ptr,
            .large = (try arena.alloc(u32, members.len)).ptr,
            .looked_at = (try arena.alloc(u32, members.len)).ptr,
            .found = (try arena.alloc(u32, members.len)).ptr,
        };
    }

    /// Puts everybody into their squares. It counts first, so that all of a number stand side by side.
    pub fn gather(self: *Crowd) void {
        const firsts = self.firsts[0 .. self.numbers + 1];
        @memset(firsts, 0);
        @memset(self.looked_at[0..self.count], 0);
        self.large_count = 0;

        for (self.members[0..self.count], 0..) |*member, index| {
            const squares = self.squaresOf(member) orelse {
                self.large[self.large_count] = @intCast(index);
                self.large_count += 1;
                continue;
            };
            var next: ?Square = squares.low;
            while (next) |square| : (next = squares.after(square)) firsts[self.numberOf(square)] += 1;
        }

        var sum: u32 = 0;
        for (firsts) |*first| {
            sum += first.*;
            first.* = sum;
        }
        for (self.members[0..self.count], 0..) |*member, index| {
            const squares = self.squaresOf(member) orelse continue;
            var next: ?Square = squares.low;
            while (next) |square| : (next = squares.after(square)) {
                const first = &firsts[self.numberOf(square)];
                first.* -= 1;
                self.lists[first.*] = @intCast(index);
            }
        }
    }

    /// Whose box is nearer to a place than `reach`, in the order in which they were given. It lasts until the next question.
    pub fn near(self: *Crowd, place: V3, reach: f32) []const u32 {
        return self.ask(Around{ .place = place, .reach = reach, .squares = .around(place, reach) });
    }

    /// The same for those who may touch a way, which are some more than those who do.
    pub fn onWay(self: *Crowd, from: V3, along: V3, reach: f32) []const u32 {
        return self.ask(Way{ .from = from, .along = along, .reach = reach, .slack = self.slack });
    }

    fn squaresOf(self: *const Crowd, member: *const Member) ?Squares {
        const squares: Squares = .around(member.middle, member.radius + self.slack);
        return if (squares.count() > most_squares) null else squares;
    }

    fn numberOf(self: *const Crowd, square: Square) u32 {
        const mixed = @as(u32, @bitCast(square.x)) *% 0x9e3779b1 ^ @as(u32, @bitCast(square.z)) *% 0x85ebca77;
        return (mixed ^ mixed >> 15) & (self.numbers - 1);
    }

    fn ask(self: *Crowd, question: anytype) []const u32 {
        self.found_count = 0;
        self.question += 1;
        if (question.countOfSquares() >= self.count) {
            for (0..self.count) |index| self.look(@intCast(index), question);
            return self.found[0..self.found_count];
        }

        for (self.large[0..self.large_count]) |index| self.look(index, question);
        var next: ?Square = question.first();
        while (next) |square| : (next = question.after(square)) {
            const number = self.numberOf(square);
            for (self.lists[self.firsts[number]..self.firsts[number + 1]]) |index| self.look(index, question);
        }
        const found = self.found[0..self.found_count];
        std.mem.sortUnstable(u32, found, {}, std.sort.asc(u32));
        return found;
    }

    fn look(self: *Crowd, index: u32, question: anytype) void {
        if (self.looked_at[index] == self.question) return;
        self.looked_at[index] = self.question;
        if (!question.meets(&self.members[index])) return;
        self.found[self.found_count] = index;
        self.found_count += 1;
    }
};

const Square = struct { x: i32, z: i32 };

const Squares = struct {
    low: Square,
    high: Square,

    fn around(middle: V3, reach: f32) Squares {
        return .{
            .low = .{ .x = lineOf(middle[0] - reach), .z = lineOf(middle[2] - reach) },
            .high = .{ .x = lineOf(middle[0] + reach), .z = lineOf(middle[2] + reach) },
        };
    }

    fn count(self: Squares) u64 {
        return @as(u64, @intCast(self.high.x - self.low.x + 1)) * @as(u64, @intCast(self.high.z - self.low.z + 1));
    }

    /// Line by line.
    fn after(self: Squares, square: Square) ?Square {
        if (square.x < self.high.x) return .{ .x = square.x + 1, .z = square.z };
        return if (square.z < self.high.z) .{ .x = self.low.x, .z = square.z + 1 } else null;
    }
};

/// A place that is nowhere sane still has one.
fn lineOf(place: f32) i32 {
    const farthest = 1 << 24;
    return if (std.math.isNan(place)) 0 else @intFromFloat(@floor(std.math.clamp(place / side, -farthest, farthest)));
}

/// All around a place.
const Around = struct {
    place: V3,
    reach: f32,
    squares: Squares,

    fn countOfSquares(self: Around) u64 {
        return self.squares.count();
    }

    fn first(self: Around) Square {
        return self.squares.low;
    }

    fn after(self: Around, square: Square) ?Square {
        return self.squares.after(square);
    }

    fn meets(self: Around, member: *const Member) bool {
        const farthest = self.reach + member.radius;
        const away = @as(V3, member.middle) - self.place;
        return math.dot(away, away) < farthest * farthest and member.distanceTo(self.place) < self.reach;
    }
};

/// Straight ahead. It leaves each square over the side that comes first.
const Way = struct {
    from: V3,
    along: V3,
    reach: f32,
    slack: f32,

    fn countOfSquares(self: Way) u64 {
        const flat = (@abs(self.along[0]) + @abs(self.along[2])) * self.reach;
        return @intFromFloat(@min(flat / side + 2, 1 << 30));
    }

    fn first(self: Way) Square {
        return .{ .x = lineOf(self.from[0]), .z = lineOf(self.from[2]) };
    }

    fn after(self: Way, square: Square) ?Square {
        const to_x = distanceTo(self.from[0], self.along[0], square.x);
        const to_z = distanceTo(self.from[2], self.along[2], square.z);
        if (@min(to_x, to_z) > self.reach) return null;
        return if (to_x < to_z)
            .{ .x = square.x + step(self.along[0]), .z = square.z }
        else
            .{ .x = square.x, .z = square.z + step(self.along[2]) };
    }

    /// How far it goes in this line of squares.
    fn distanceTo(from: f32, along: f32, line: i32) f32 {
        if (@abs(along) < 1e-6) return std.math.inf(f32);
        const end: f32 = @floatFromInt(if (along > 0) line + 1 else line);
        return (end * side - from) / along;
    }

    fn step(along: f32) i32 {
        return if (along > 0) 1 else -1;
    }

    fn meets(self: Way, member: *const Member) bool {
        const away = @as(V3, member.middle) - self.from;
        const nearest = std.math.clamp(math.dot(away, self.along), 0, self.reach);
        const beside = away - self.along * splat(nearest);
        const radius = member.radius + self.slack;
        return math.dot(beside, beside) < radius * radius;
    }
};

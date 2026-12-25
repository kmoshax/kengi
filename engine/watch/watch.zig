//! What looks wrong while a match goes on, found by the engine itself. Whoever knows how something should be measures it in every
//! picture and tells it here. `check` reports it, with a picture of the worst moment.
const std = @import("std");
const math = @import("math");
const V3 = math.V3;

const max_faults = 32;
const max_lines = 64;

/// Something that must not happen, however often it was looked at.
pub const Fault = struct {
    /// In words, such as "a hand is inside a wall".
    what: []const u8,
    /// Everything up to here is fine.
    limit: f32,
    looks: u32 = 0,
    times: u32 = 0,

    worst: f32 = 0,
    /// Where and when that was, and the key of who it was.
    at: V3 = @splat(0),
    second: f32 = 0,
    who: u32 = 0,
    /// What helps to understand it, to be drawn over the picture.
    lines: [max_lines][2]V3 = undefined,
    line_count: usize = 0,

    pub fn line(self: *Fault, from: V3, to: V3) void {
        if (self.line_count == max_lines) return;
        self.lines[self.line_count] = .{ from, to };
        self.line_count += 1;
    }
};

/// One thing that was measured.
pub const Look = struct { what: []const u8, amount: f32, limit: f32, at: V3, who: u32 };

pub const Watch = struct {
    list: [max_faults]Fault = undefined,
    count: usize = 0,
    /// Seconds since the match began.
    second: f32 = 0,

    pub fn faults(self: *Watch) []Fault {
        return self.list[0..self.count];
    }

    /// Gives the fault when it was never this bad, so that lines can be added to it.
    pub fn look(self: *Watch, seen: Look) ?*Fault {
        const fault = self.find(seen);
        fault.looks += 1;
        const is_fine = seen.amount <= seen.limit;
        if (is_fine) return null;

        fault.times += 1;
        if (seen.amount <= fault.worst) return null;
        fault.worst = seen.amount;
        fault.at = seen.at;
        fault.who = seen.who;
        fault.second = self.second;
        fault.line_count = 0;
        return fault;
    }

    fn find(self: *Watch, seen: Look) *Fault {
        for (self.faults()) |*fault| {
            if (std.mem.eql(u8, fault.what, seen.what)) return fault;
        }
        std.debug.assert(self.count < max_faults);
        self.list[self.count] = .{ .what = seen.what, .limit = seen.limit };
        self.count += 1;
        return &self.list[self.count - 1];
    }
};

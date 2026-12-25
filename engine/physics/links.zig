const std = @import("std");

/// For each body the numbers of the things that belong to it. What was added last comes first.
pub const Links = struct {
    /// Where the chain of each body begins, and for each link the one after it.
    first: []u32,
    next: []u32,
    things: []u32,
    count: u32 = 0,

    const none = std.math.maxInt(u32);

    pub fn init(first: []u32, next: []u32, things: []u32) Links {
        @memset(first, none);
        return .{ .first = first, .next = next, .things = things };
    }

    pub fn add(self: *Links, body: u16, thing: usize) void {
        self.things[self.count] = @intCast(thing);
        self.next[self.count] = self.first[body];
        self.first[body] = self.count;
        self.count += 1;
    }

    pub fn of(self: *const Links, body: u16) Iterator {
        return .{ .links = self, .at = self.first[body] };
    }

    pub const Iterator = struct {
        links: *const Links,
        at: u32,

        pub fn next(self: *Iterator) ?usize {
            if (self.at == none) return null;
            defer self.at = self.links.next[self.at];
            return self.links.things[self.at];
        }
    };
};

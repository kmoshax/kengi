/// Numbers from 0 to 1 that come out the same every time (mulberry32, Tommy Ettinger, public domain).
pub const Dice = struct {
    state: u32,

    pub fn roll(self: *Dice) f64 {
        self.state +%= 0x6d2b79f5;
        var mixed = (self.state ^ (self.state >> 15)) *% (self.state | 1);
        mixed ^= mixed +% (mixed ^ (mixed >> 7)) *% (mixed | 61);
        return @as(f64, @floatFromInt(mixed ^ (mixed >> 14))) / (1 << 32);
    }

    /// A whole number below `count`.
    pub fn below(self: *Dice, count: usize) usize {
        return @intFromFloat(self.roll() * @as(f64, @floatFromInt(count)));
    }

    /// In a mixed order nothing comes first because of where it is.
    pub fn shuffle(self: *Dice, comptime Item: type, items: []Item) void {
        var left = items.len;
        while (left > 1) : (left -= 1) {
            const other = self.below(left);
            const last = items[left - 1];
            items[left - 1] = items[other];
            items[other] = last;
        }
    }
};

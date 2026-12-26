/// Which messages of the server have arrived: the newest, and which of the 64 before that one.
pub const Receipt = struct {
    newest: u32 = 0,
    /// The lowest bit is the one just before the newest.
    earlier: u64 = 0,

    pub fn has(self: Receipt, number: u32) bool {
        if (number >= self.newest) return number == self.newest;
        const distance = self.newest - number;
        return distance <= 64 and self.earlier >> @intCast(distance - 1) & 1 != 0;
    }

    pub fn add(self: *Receipt, number: u32) void {
        if (number > self.newest) {
            const further = number - self.newest;
            const with_newest = if (further <= 64) @as(u64, 1) << @intCast(further - 1) else 0;
            self.earlier = if (further < 64) self.earlier << @intCast(further) | with_newest else with_newest;
            self.newest = number;
        } else if (self.newest - number - 1 < 64) {
            self.earlier |= @as(u64, 1) << @intCast(self.newest - number - 1);
        }
    }
};

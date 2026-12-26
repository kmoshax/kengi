//! The world as the network sees it. Every entity is a row of whole numbers, and only the game knows what they mean.
//!
//! The first number of a row is the life of whoever is there. It is below zero when they are gone, and 0 as long as nobody ever was there.
//! Where nobody is, all others are 0.
/// Ticks from one time that the server says what has changed to the next.
pub const every = 2;

pub const max_numbers = 1 << 18;
pub const max_rows = 1 << 14;
pub const max_sorts = 64;
/// All numbers in one row of each sort, together.
pub const max_columns = 1 << 12;

/// All entities of one name. Their rows lie one after the other.
pub const Sort = extern struct {
    /// Its first number in the world, its first row among all rows, and its first column among those of all sorts.
    first_number: u32,
    first_row: u32,
    first_column: u32,
    /// How many numbers are in a row, and how many rows there are.
    width: u32,
    count: u32,
    /// Each of them is played by the player whose number is its place.
    is_played: bool,

    pub fn holds(self: *const Sort, row: u32) bool {
        return row >= self.first_row and row < self.first_row + self.count;
    }

    /// Where the numbers of a row begin in a world.
    pub fn start(self: *const Sort, row: u32) usize {
        return self.first_number + (row - self.first_row) * self.width;
    }
};

pub const Sorts = extern struct {
    count: u32,
    list: [max_sorts]Sort,

    pub fn all(self: *const Sorts) []const Sort {
        return self.list[0..@min(self.count, max_sorts)];
    }

    pub fn rowCount(self: *const Sorts) u32 {
        const sorts = self.all();
        return if (sorts.len == 0) 0 else sorts[sorts.len - 1].first_row + sorts[sorts.len - 1].count;
    }

    pub fn of(self: *const Sorts, row: u32) ?*const Sort {
        for (self.all()) |*sort| if (sort.holds(row)) return sort;
        return null;
    }
};

/// What a player's computer knows of the world.
///
/// The server tells of each entity apart from all others, whenever there is room for it. So nobody has the whole world of any tick, but of
/// each entity some ticks at which it is known how it was:
///
/// - Between two of them it went from one to the other. That is how it is seen.
/// - After the last one nobody knows. It is seen as it was then, until the server says something newer.
/// - What stands still is not told again. Once it moves, the server also says until when it stood.
pub const Knowledge = extern struct {
    /// So many ticks of each row are kept.
    pub const depth = 32;
    /// How far back the server may mean with "as it was then".
    pub const reach = (depth - 1) * every;

    /// Of which build of the game the numbers are.
    layout: u64,
    /// The last tick that is known of each row, or 0.
    newest: [max_rows]u32,
    ticks: [max_rows][depth]u32,
    numbers: [depth][max_numbers]i64,

    /// The known ticks around a moment, or 0 where there is none.
    pub const Around = struct { before: u32, after: u32 };

    pub fn forget(self: *Knowledge, layout: u64) void {
        self.layout = layout;
        @memset(&self.newest, 0);
        for (&self.ticks) |*known| known.* = @splat(0);
    }

    fn placeOf(tick: u32) usize {
        return tick / every % depth;
    }

    /// The numbers of a row at a tick that is known, or is about to be.
    pub fn at(self: *Knowledge, sort: *const Sort, row: u32, tick: u32) []i64 {
        return self.numbers[placeOf(tick)][sort.start(row)..][0..sort.width];
    }

    pub fn around(self: *const Knowledge, row: u32, time: f64) Around {
        const tick: u32 = @intFromFloat(@max(0, time));
        return .{ .before = self.lastUntil(row, tick), .after = self.firstAfter(row, tick) };
    }

    fn lastUntil(self: *const Knowledge, row: u32, tick: u32) u32 {
        if (self.newest[row] <= tick) return self.newest[row];
        var last: u32 = 0;
        for (self.ticks[row]) |known| if (known <= tick) {
            last = @max(last, known);
        };
        return last;
    }

    fn firstAfter(self: *const Knowledge, row: u32, tick: u32) u32 {
        if (self.newest[row] <= tick) return 0;
        var first = self.newest[row];
        for (self.ticks[row]) |known| if (known > tick) {
            first = @min(first, known);
        };
        return first;
    }

    /// At `tick` the row still was as we knew it. Gives how that is, or nothing when we never did.
    pub fn stood(self: *Knowledge, sort: *const Sort, row: u32, tick: u32) ?[]const i64 {
        const last = self.lastUntil(row, tick);
        if (last == 0) return null;

        const known = self.at(sort, row, last);
        const holds_newer = self.ticks[row][placeOf(tick)] > tick;
        if (last == tick or holds_newer) return known;

        const place = self.at(sort, row, tick);
        if (place.ptr != known.ptr) @memcpy(place, known);
        self.learn(row, tick);
        return place;
    }

    /// What `at` gives for this tick is right from now on.
    pub fn learn(self: *Knowledge, row: u32, tick: u32) void {
        self.ticks[row][placeOf(tick)] = tick;
        self.newest[row] = @max(self.newest[row], tick);
    }

    /// How a row was at `tick` has just come, while the picture is at `showing`. Until now it was seen standing at the end of what we knew,
    /// so that is where it goes on from, and what we knew may be so old that its place is needed now.
    pub fn goOn(self: *Knowledge, sort: *const Sort, row: u32, showing: u32, tick: u32) void {
        const now = showing - showing % every;
        if (self.newest[row] < now and now < tick) _ = self.stood(sort, row, now);
    }
};

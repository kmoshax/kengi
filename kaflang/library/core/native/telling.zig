//! What a broken program says before it stops: why, and the lines of kaflang that led there. `apart.zig` makes it an object of its own.
const std = @import("std");
const debug = std.debug;

/// The name of `tell` when it is an object of its own.
pub const name = "kaf tell";

/// What a shell says about a program that gave up.
pub const broken = 134;

/// More than these would hide why it happened.
const most_shown = 12;

/// The two objects call functions of Zig in different ways, so this is made of what both know.
pub const Crash = extern struct {
    why: [*]const u8,
    why_len: usize,
    /// As the program has them, for each line of its Zig file.
    lines: [*]const u8,
    lines_len: usize,
    /// 0 when it is not known.
    address: usize,
    context: ?*const anyopaque,
};

pub fn tell(crash: *const Crash) callconv(.c) noreturn {
    const why = crash.why[0..crash.why_len];
    var addresses: [128]usize = undefined;
    const trace = debug.captureCurrentStackTrace(.{
        .first_address = if (crash.address == 0) null else crash.address,
        .context = @ptrCast(@alignCast(crash.context)),
        .allow_unsafe_unwind = crash.context != null,
    }, &addresses);

    var telling: Telling = .{ .why = why, .lines = crash.lines[0..crash.lines_len] };
    // Each address is where the call goes on, and the call itself is before that.
    for (trace.return_addresses) |address| telling.addCallsAt(address -| 1);
    if (telling.count == 0) debug.print("{s}\n", .{why});
    std.process.exit(broken);
}

const Telling = struct {
    why: []const u8,
    lines: []const u8,
    count: usize = 0,
    last: Place = .{ .file = "", .line = "" },

    /// Several, when the compiler has put functions into each other.
    fn addCallsAt(self: *Telling, address: usize) void {
        const allocator = debug.getDebugInfoAllocator();
        const info = debug.getSelfDebugInfo() catch return;
        var symbols: std.ArrayList(debug.Symbol) = .empty;
        info.getSymbols(std.Options.debug_io, allocator, allocator, address, true, &symbols) catch return;
        for (symbols.items) |symbol| {
            const location = symbol.source_location orelse continue;
            const folder = std.fs.path.dirname(location.file_name) orelse continue;
            const is_made = std.mem.eql(u8, std.fs.path.basename(folder), ".made");
            if (is_made) self.add(lineOf(self.lines, location.line) orelse continue);
        }
    }

    fn add(self: *Telling, place: Place) void {
        const is_again = std.mem.eql(u8, place.file, self.last.file) and std.mem.eql(u8, place.line, self.last.line);
        if (is_again or self.count == most_shown) return;
        if (self.count == 0)
            debug.print("{s}:{s}: {s}\n", .{ place.file, place.line, self.why })
        else
            debug.print("    called from {s}:{s}\n", .{ place.file, place.line });
        self.last = place;
        self.count += 1;
    }
};

/// A line that somebody wrote.
const Place = struct { file: []const u8, line: []const u8 };

/// The last one in the list that does not come after it.
fn lineOf(all: []const u8, wanted: usize) ?Place {
    var file: []const u8 = "";
    var found: ?Place = null;
    var lines = std.mem.splitScalar(u8, all, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, " ")) {
            file = line;
            continue;
        }
        var numbers = std.mem.splitScalar(u8, line[1..], ' ');
        const number = std.fmt.parseInt(usize, numbers.first(), 10) catch return null;
        if (number > wanted) break;
        found = .{ .file = file, .line = numbers.rest() };
    }
    const place = found orelse return null;
    return if (std.mem.eql(u8, place.line, "0")) null else place;
}

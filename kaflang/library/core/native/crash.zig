//! What a broken program says before it stops: why, and the lines of kaflang that led there.
const std = @import("std");
const debug = std.debug;
const process = @import("process.zig");
/// The Zig file of the program.
const program = @import("root");
const usual = debug.FullPanic(crashed);

/// More than these would hide why it happened.
const most_shown = 12;

/// What a shell says about a program that gave up.
const broken = 134;

var is_crashing = false;

pub noinline fn crash(why: []const u8) noreturn {
    crashed(why, @returnAddress());
}

fn crashed(why: []const u8, address: ?usize) noreturn {
    stop(why, .{ .first_address = address });
}

/// Only a stack that is full can bring a program here.
pub fn fellOver(_: ?usize, _: []const u8, context: ?debug.CpuContextPtr) noreturn {
    stop("functions called each other until there was no room left", .{ .context = context, .allow_unsafe_unwind = true });
}

fn stop(why: []const u8, from: debug.StackUnwindOptions) noreturn {
    // Even telling about it went wrong.
    if (is_crashing) std.process.exit(broken);
    is_crashing = true;
    process.flush();

    var addresses: [128]usize = undefined;
    const trace = debug.captureCurrentStackTrace(from, &addresses);
    var telling: Telling = .{ .why = why };
    // Each address is where the call goes on, and the call itself is before that.
    for (trace.return_addresses) |address| telling.addCallsAt(address -| 1);
    if (telling.count == 0) debug.print("{s}\n", .{why});
    std.process.exit(broken);
}

const Telling = struct {
    why: []const u8,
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
            if (is_made) self.add(lineOf(location.line) orelse continue);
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
fn lineOf(wanted: usize) ?Place {
    var file: []const u8 = "";
    var found: ?Place = null;
    var lines = std.mem.splitScalar(u8, program.lines, '\n');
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

/// Zig calls these when a check fails. The first ones are about what programs do, and the others only happen when
/// `kaf` is wrong.
pub const Panic = struct {
    pub const call = crashed;

    pub fn outOfBounds(index: usize, count: usize) noreturn {
        debug.panicExtra(@returnAddress(), "there is no place {d} in a list of {d}", .{ signed(index), count });
    }

    pub fn startGreaterThanEnd(start: usize, end: usize) noreturn {
        debug.panicExtra(@returnAddress(), "nothing goes from place {d} to place {d}", .{ signed(start), signed(end) });
    }

    pub fn integerOverflow() noreturn {
        crashed("the result does not fit into its type", @returnAddress());
    }

    pub fn integerOutOfBounds() noreturn {
        crashed("this number does not fit into the other type", @returnAddress());
    }

    pub fn integerPartOutOfBounds() noreturn {
        crashed("this number is too big to be whole", @returnAddress());
    }

    pub fn divideByZero() noreturn {
        crashed("a number was divided by 0", @returnAddress());
    }

    pub const sentinelMismatch = usual.sentinelMismatch;
    pub const unwrapError = usual.unwrapError;
    pub const inactiveUnionField = usual.inactiveUnionField;
    pub const sliceCastLenRemainder = usual.sliceCastLenRemainder;
    pub const reachedUnreachable = usual.reachedUnreachable;
    pub const unwrapNull = usual.unwrapNull;
    pub const castToNull = usual.castToNull;
    pub const incorrectAlignment = usual.incorrectAlignment;
    pub const invalidErrorCode = usual.invalidErrorCode;
    pub const unexpectedErrorCode = usual.unexpectedErrorCode;
    pub const shlOverflow = usual.shlOverflow;
    pub const shrOverflow = usual.shrOverflow;
    pub const exactDivisionRemainder = usual.exactDivisionRemainder;
    pub const corruptSwitch = usual.corruptSwitch;
    pub const shiftRhsTooBig = usual.shiftRhsTooBig;
    pub const invalidEnumValue = usual.invalidEnumValue;
    pub const forLenMismatch = usual.forLenMismatch;
    pub const copyLenMismatch = usual.copyLenMismatch;
    pub const memcpyAlias = usual.memcpyAlias;
    pub const noreturnReturned = usual.noreturnReturned;
    pub const loadUninstantiableType = usual.loadUninstantiableType;
};

/// What is below zero in kaflang is very large in Zig.
fn signed(index: usize) i64 {
    return @bitCast(@as(u64, index));
}

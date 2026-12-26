//! What stops a broken program.
const std = @import("std");
const debug = std.debug;
const process = @import("process.zig");
const telling = @import("telling.zig");
const broken = telling.broken;
/// The Zig file of the program.
const program = @import("root");
const usual = debug.FullPanic(crashed);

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
    if (process.before_end) |do| do();

    tell(&.{
        .why = why.ptr,
        .why_len = why.len,
        .lines = program.lines.ptr,
        .lines_len = program.lines.len,
        .address = from.first_address orelse 0,
        .context = @ptrCast(from.context),
    });
}

/// Reading what Zig wrote down about a program takes more code than most programs have, so it may be an object of its own.
const tell: *const @TypeOf(telling.tell) = if (@hasDecl(program, "tells_apart")) @extern(*const @TypeOf(telling.tell), .{ .name = telling.name }) else &telling.tell;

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

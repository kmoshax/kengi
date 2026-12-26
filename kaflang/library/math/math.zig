const std = @import("std");
const core = @import("core");
const Text = core.Text;

pub fn sin(angle: f64) f64 {
    return @sin(angle);
}

pub fn cos(angle: f64) f64 {
    return @cos(angle);
}

pub fn tan(angle: f64) f64 {
    return @tan(angle);
}

pub fn angleOf(y: f64, x: f64) f64 {
    return std.math.atan2(y, x);
}

pub fn power(value: f64, exponent: f64) f64 {
    return std.math.pow(f64, value, exponent);
}

pub fn exp(value: f64) f64 {
    return @exp(value);
}

pub fn log(value: f64) f64 {
    return @log(value);
}

pub fn fixed(value: f64, decimals: i64) Text {
    if (decimals < 0 or decimals > most_decimals) core.crash("a number is written with 0 to 100 decimals");
    var buffer: [std.fmt.float.bufferSize(.decimal, f64) + most_decimals]u8 = undefined;
    const written = std.fmt.float.render(&buffer, value, .{ .mode = .decimal, .precision = @intCast(decimals) }) catch unreachable;

    // What is almost nothing is written as nothing, and that has no sign.
    const is_nothing = std.mem.findNone(u8, written, "-0.") == null;
    return .of(if (is_nothing) std.mem.trimStart(u8, written, "-") else written);
}

const most_decimals = 100;

/// Turns every bit of the number into all others (Steele and others 2014, "splitmix").
pub fn chance(number: i64) f64 {
    var bits: u64 = @as(u64, @bitCast(number)) +% 0x9e3779b97f4a7c15;
    bits = (bits ^ (bits >> 30)) *% 0xbf58476d1ce4e5b9;
    bits = (bits ^ (bits >> 27)) *% 0x94d049bb133111eb;
    bits ^= bits >> 31;
    return @as(f64, @floatFromInt(bits >> 11)) / (1 << 53);
}

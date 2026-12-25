const std = @import("std");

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

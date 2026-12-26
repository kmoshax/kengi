pub fn seconds(nanoseconds: i96) f32 {
    return @floatCast(@as(f64, @floatFromInt(nanoseconds)) / 1e9);
}

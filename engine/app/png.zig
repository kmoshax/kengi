//! Writes a picture as a PNG file. It does not compress: these files are for looking at once.
const std = @import("std");

pub fn write(gpa: std.mem.Allocator, io: std.Io, path: []const u8, rgba: []const u8, width: u32, height: u32) !void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var data: std.ArrayList(u8) = .empty;
    defer data.deinit(gpa);
    try data.appendSlice(gpa, &.{ 0x78, 0x01 });
    const line = @as(usize, width) * 3 + 1;
    const raw = try gpa.alloc(u8, line * height);
    defer gpa.free(raw);
    for (0..height) |y| {
        raw[y * line] = 0;
        for (0..width) |x| @memcpy(raw[y * line + 1 + x * 3 ..][0..3], rgba[(y * width + x) * 4 ..][0..3]);
    }
    var at: usize = 0;
    while (at < raw.len) {
        const n: u16 = @intCast(@min(65535, raw.len - at));
        try data.append(gpa, @intFromBool(at + n == raw.len));
        try data.appendSlice(gpa, std.mem.asBytes(&std.mem.nativeToLittle(u16, n)));
        try data.appendSlice(gpa, std.mem.asBytes(&std.mem.nativeToLittle(u16, ~n)));
        try data.appendSlice(gpa, raw[at..][0..n]);
        at += n;
    }
    try data.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, std.hash.Adler32.hash(raw))));

    try out.appendSlice(gpa, "\x89PNG\r\n\x1a\n");
    var head: [13]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 8, 2, 0, 0, 0 };
    std.mem.writeInt(u32, head[0..4], width, .big);
    std.mem.writeInt(u32, head[4..8], height, .big);
    try chunk(gpa, &out, "IHDR", &head);
    try chunk(gpa, &out, "IDAT", data.items);
    try chunk(gpa, &out, "IEND", "");
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.items });
}
fn chunk(gpa: std.mem.Allocator, out: *std.ArrayList(u8), name: *const [4]u8, data: []const u8) !void {
    try out.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, @intCast(data.len))));
    const from = out.items.len;
    try out.appendSlice(gpa, name);
    try out.appendSlice(gpa, data);
    try out.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, std.hash.Crc32.hash(out.items[from..]))));
}

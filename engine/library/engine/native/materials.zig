//! What a game says that things are made of, as the GPU wants it.
const std = @import("std");
const bridge = @import("bridge");
const gpu = @import("shaders");
const math = @import("math");
const work = @import("work.zig");
const V3 = math.V3;

/// Those that this program named so far. Most are named before the engine can be told.
var scans: [bridge.max_scans]bridge.Scan = undefined;
var scan_count: u32 = 0;
var is_told = false;

pub fn begin() void {
    is_told = true;
    work.shared.scan_count = 0;
    for (0..scan_count) |number| tell(number);
}

fn tell(number: usize) void {
    work.shared.scans[number] = scans[number];
    work.shared.scan_count = scan_count;
}

/// For other libraries.
pub fn materialOf(material: anytype) gpu.Material {
    return .{
        .tint = brightnessOf(@floatCast(material.color)),
        .kind = switch (material.surface) {
            .scanned => |with| numberOf(scanOf(with.scan)),
            inline else => |_, surface| @field(gpu.Surface, @tagName(surface)),
        },
    };
}

/// The same for leaves.
pub fn sheetOf(sheet: anytype) gpu.Material {
    return .{ .tint = brightnessOf(@floatCast(sheet.color)), .kind = numberOf(scanOf(sheet.scan)) };
}

/// Colours are written as they look on a screen. Light calculates with how bright they are.
pub fn brightnessOf(color: V3) V3 {
    var bright: [3]f32 = color;
    for (&bright) |*part| part.* = std.math.pow(f32, part.*, 2.2);
    return bright;
}

pub fn scanOf(wanted: anytype) bridge.Scan {
    const name = wanted.name.slice();
    var scan: bridge.Scan = .{ .wide = @floatCast(wanted.wide), .colors = if (wanted.isMatched) .matched else .dyed };
    if (name.len > scan.name.len) std.debug.panic("the name of the scanned material {s} is too long", .{name});
    @memcpy(scan.name[0..name.len], name);
    return scan;
}

fn numberOf(scan: bridge.Scan) gpu.Surface {
    const number = for (scans[0..scan_count], 0..) |known, number| {
        if (std.meta.eql(known, scan)) break number;
    } else add(scan);
    return @fromBackingInt(@intCast(gpu.first_scan + number));
}

fn add(scan: bridge.Scan) usize {
    const number = scan_count;
    if (number == scans.len) std.debug.panic("a game can use {d} scanned materials", .{scans.len});
    scans[number] = scan;
    scan_count += 1;
    if (is_told) tell(number);
    return number;
}

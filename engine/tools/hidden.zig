//! Looks for skin that lies deep under the clothes of people in .vrm files.
//!     hidden <file.vrm> ...
const std = @import("std");
const tailor = @import("tailor");

pub fn main(init: std.process.Init) !u8 {
    var is_fine = true;
    for ((try init.minimal.args.toSlice(init.arena.allocator()))[1..]) |path| {
        var memory: std.heap.ArenaAllocator = .init(init.gpa);
        defer memory.deinit();

        const file = std.Io.Dir.cwd().readFileAlloc(init.io, path, memory.allocator(), .unlimited) catch |why| {
            std.debug.print("cannot read {s}: {t}\n", .{ path, why });
            return 1;
        };
        const hidden = tailor.hidden.skinIn(memory.allocator(), file) catch |why| {
            std.debug.print("cannot understand {s}: {t}\n", .{ path, why });
            return 1;
        };
        if (hidden == 0) continue;
        is_fine = false;
        const size = hidden * 100 * 100;
        std.debug.print("{s}: {d:.0} square centimetres of skin lie deep under the clothes, and come through when it bends\n", .{ path, size });
    }
    return @intFromBool(!is_fine);
}

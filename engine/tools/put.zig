//! Puts a program where it is started from, if it is another one than the one that is there.
//!     put <program> <folder> <name>
//! It compares what is in both, because the compiler changes a program in place and may leave the time of the file as it was.
const std = @import("std");
const Dir = std.Io.Dir;

pub fn main(init: std.process.Init) !void {
    const memory = init.arena.allocator();
    const words = try init.minimal.args.toSlice(memory);

    const folder = try Dir.cwd().createDirPathOpen(init.io, words[2], .{});
    const made = try Dir.cwd().readFileAlloc(init.io, words[1], memory, .unlimited);
    const there = folder.readFileAlloc(init.io, words[3], memory, .unlimited) catch "";
    if (std.mem.eql(u8, made, there)) return;

    var file = try folder.createFileAtomic(init.io, words[3], .{ .permissions = .executable_file, .replace = true });
    defer file.deinit(init.io);
    try file.file.writeStreamingAll(init.io, made);
    try file.replace(init.io);
}

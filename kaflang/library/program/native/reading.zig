//! What somebody writes to this program, line by line.
const std = @import("std");
const core = @import("core");
const Text = core.Text;

var buffer: [1 << 16]u8 = undefined;
var from: ?std.Io.File.Reader = null;
/// Two that ask at the same time get a line each.
var mutex: std.Io.Mutex = .init;

pub fn readLine() ?Text {
    return .own(core.beside(nextLine, .{}) orelse return null);
}

fn nextLine() ?[]u8 {
    mutex.lockUncancelable(core.io.*);
    defer mutex.unlock(core.io.*);
    if (from == null) from = std.Io.File.stdin().readerStreaming(core.io.*, &buffer);
    const reader = &from.?.interface;

    var line: std.Io.Writer.Allocating = .init(core.memory.*);
    const count = reader.streamDelimiterEnding(&line.writer, '\n') catch |why| switch (why) {
        // Nobody can write any more.
        error.ReadFailed => line.written().len,
        error.WriteFailed => @panic("there is no memory left"),
    };
    const has_end = reader.bufferedLen() > 0;
    if (has_end) reader.toss(1);
    if (count == 0 and !has_end) {
        line.deinit();
        return null;
    }
    return line.toOwnedSlice() catch @panic("there is no memory left");
}

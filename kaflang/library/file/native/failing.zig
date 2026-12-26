//! What went wrong with a file, in words.
const core = @import("core");
const Text = core.Text;

pub fn Result(comptime Good: type) type {
    return core.Result(Good, Text);
}

pub fn sentence(comptime what: []const u8, path: Text, why: anyerror) Text {
    const reason: []const u8 = switch (why) {
        error.FileNotFound => "it is not there",
        error.AccessDenied, error.PermissionDenied => "that is not allowed",
        error.IsDir => "it is a folder",
        error.NotDir => "it is no folder",
        error.DirNotEmpty => "there is something in it",
        error.NoSpaceLeft => "the disk is full",
        error.CrossDevice => "the other place is on another disk",
        error.WouldBlock => "somebody else has it open",
        error.EndOfStream => "it ends before that",
        else => @errorName(why),
    };
    return core.join([_]Text{ .fixed("cannot " ++ what ++ " "), path, .fixed(": "), .fixed(reason) });
}

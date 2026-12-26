//! Starts a program.
const std = @import("std");
const core = @import("core");
const all = @import("all.zig");
const looking = @import("looking.zig");
const Running = @import("kept.zig").Running;
const linux = std.os.linux;
const Text = core.Text;

/// In the order in which `program.kf` gives it.
const How = struct {
    name: Text,
    arguments: core.List(Text),
    folder: Text,
    environment: core.Map(Text, Text),
    input: core.List(u8),
    is_shown: bool,
    patience: ?f64,
};

pub fn begin(name: Text, arguments: core.List(Text), folder: Text, environment: core.Map(Text, Text), input: core.List(u8), is_shown: bool, patience: ?f64) core.Result(Running, Text) {
    return started(.{ .name = name, .arguments = arguments, .folder = folder, .environment = environment, .input = input, .is_shown = is_shown, .patience = patience });
}

fn started(how: How) core.Result(Running, Text) {
    // Whatever this program has printed comes first.
    core.flush();
    const kept = all.place();
    kept.child = start(how) catch |why| {
        all.free(kept);
        return .{ .bad = sentence(how.name, how.folder, why) };
    };
    kept.group.store(kept.child.id.?, .release);
    kept.name = how.name.copied();
    kept.patience = how.patience;
    kept.input = core.lasting.dupe(u8, how.input.items) catch @panic("there is no memory left");
    kept.unwanted = @intCast(linux.eventfd(0, linux.EFD.CLOEXEC));
    kept.is_used = true;
    all.add(kept);
    kept.looking = core.io.concurrent(looking.look, .{kept}) catch @panic("there is no thread left that could look after a program");
    return .{ .good = .{ .kept = kept, .life = kept.life } };
}

fn start(how: How) !std.process.Child {
    var arena: std.heap.ArenaAllocator = .init(core.lasting);
    defer arena.deinit();
    const words = try arena.allocator().alloc([]const u8, how.arguments.items.len + 1);
    words[0] = how.name.slice();
    for (how.arguments.items, words[1..]) |argument, *word| word.* = argument.slice();

    var environment = try core.environ.createMap(arena.allocator());
    for (how.environment.keySlice(), how.environment.valueSlice()) |key, value| try environment.put(key.slice(), value.slice());

    const prints: std.process.SpawnOptions.StdIo = if (how.is_shown) .inherit else .pipe;
    return std.process.spawn(core.io.*, .{
        .argv = words,
        .cwd = .{ .path = how.folder.slice() },
        .environ_map = &environment,
        .stdin = if (how.input.items.len > 0) .pipe else .ignore,
        .stdout = prints,
        .stderr = prints,
        // It leads a group of its own, with everything that it starts.
        .pgid = 0,
    });
}

fn sentence(name: Text, folder: Text, why: anyerror) Text {
    const is_folder_there = if (std.Io.Dir.cwd().access(core.io.*, folder.slice(), .{})) true else |_| false;
    if (!is_folder_there) return core.join(.{ Text.fixed("cannot start "), name, Text.fixed(" in "), folder, Text.fixed(": there is no such folder") });
    const reason: []const u8 = switch (why) {
        error.FileNotFound => "there is no such program",
        error.AccessDenied, error.PermissionDenied => "that is not allowed",
        else => @errorName(why),
    };
    return core.join(.{ Text.fixed("cannot start "), name, Text.fixed(": "), Text.fixed(reason) });
}

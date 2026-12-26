//! What libraries remember besides the entities, such as what physics knows about things that lie on each other. The next program gets it
//! together with the world, so everything goes on as if nothing had happened. What has changed its form is left out and begins anew.
const std = @import("std");
const bridge = @import("bridge");
const formOf = @import("scene").members.formOf;
const work = @import("work.zig");
const added = @import("walls.zig").added;

const Head = extern struct { mark: u64, size: u64 };

const size = total: {
    var sum: usize = 0;
    for (added) |Part| if (@hasDecl(Part, "Memory")) {
        sum += @sizeOf(Head) + @sizeOf(Part.Memory);
    };
    if (sum > bridge.max_memory) @compileError(std.fmt.comptimePrint(
        "the libraries remember {d} bytes, and there is only room for {d}",
        .{ sum, bridge.max_memory },
    ));
    break :total sum;
};

pub fn keep() void {
    const shared = work.shared;
    var at: usize = 0;
    inline for (added) |Part| if (@hasDecl(Part, "Memory")) {
        const memory = Part.remember();
        for ([_][]const u8{ std.mem.asBytes(&headOf(Part)), std.mem.asBytes(&memory) }) |bytes| {
            @memcpy(shared.memory[at..][0..bytes.len], bytes);
            at += bytes.len;
        }
    };
    shared.memory_len = size;
}

pub fn recall() void {
    var left: []const u8 = work.shared.memory[0..@min(work.shared.memory_len, bridge.max_memory)];
    while (left.len >= @sizeOf(Head)) {
        const head = std.mem.bytesToValue(Head, left[0..@sizeOf(Head)]);
        left = left[@sizeOf(Head)..];
        if (head.size > left.len) return;
        give(head, left[0..head.size]);
        left = left[head.size..];
    }
}

fn give(head: Head, bytes: []const u8) void {
    inline for (added) |Part| if (@hasDecl(Part, "Memory")) {
        if (std.meta.eql(head, headOf(Part))) Part.recall(std.mem.bytesToValue(Part.Memory, bytes[0..@sizeOf(Part.Memory)]));
    };
}

fn headOf(comptime Part: type) Head {
    const mark = comptime mark: {
        @setEvalBranchQuota(100_000);
        break :mark std.hash.Fnv1a_64.hash(@typeName(Part) ++ ": " ++ formOf(Part.Memory));
    };
    return .{ .mark = mark, .size = @sizeOf(Part.Memory) };
}

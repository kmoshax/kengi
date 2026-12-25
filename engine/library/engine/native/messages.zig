//! What things send each other. It arrives after all of them had their update, in the order in which it was sent.
const std = @import("std");
const core = @import("core");
const At = @import("things.zig").At;
const work = @import("work.zig");
const things = @import("world.zig").things;

/// Nobody means to send more than this in one tick.
const most = 1 << 16;

const Message = struct { to: At, sent: *const anyopaque, arrive: *const fn (At, *const anyopaque) void };

var waiting: std.ArrayList(Message) = .empty;
var leaving: std.ArrayList(At) = .empty;

pub fn send(to: At, handler: anytype, given: anytype) void {
    if (work.current.is_guess) return;
    const known = if (@typeInfo(@TypeOf(handler)) == .optional) handler orelse return else handler;

    const Sent = struct {
        handler: @TypeOf(known),
        given: @TypeOf(given),

        fn arrive(receiver: At, message: *const anyopaque) void {
            const self: *const @This() = @ptrCast(@alignCast(message));
            const next: work.Work = .{ .who = receiver, .own = work.now, .others = work.now, .clock = work.current.clock };
            notice(work.do(next, self.handler, self.given));
        }
    };
    const sent = core.memory.create(Sent) catch @panic("there is no memory left");
    sent.* = .{ .handler = known, .given = given };
    waiting.append(core.memory.*, .{ .to = to, .sent = sent, .arrive = Sent.arrive }) catch @panic("there is no memory left");
}

pub fn remove(at: At) void {
    if (work.current.is_guess) return;
    inline for (things, 0..) |Known, index| if (at.thing == index) {
        const place = work.now.pool(Known).find(at) orelse return;
        if (place.is_leaving) return;
        place.is_leaving = true;
        leaving.append(core.memory.*, at) catch @panic("there is no memory left");
    };
}

/// Until nothing is left, also of what is sent meanwhile.
pub fn deliver() void {
    var next: usize = 0;
    while (next < waiting.items.len) : (next += 1) {
        if (next == most) @panic("things go on sending each other something without end");
        const message = waiting.items[next];
        if (message.to.isThere()) message.arrive(message.to, message.sent);
    }
    waiting = .empty;

    for (leaving.items) |at| takeAway(at);
    leaving = .empty;
}

fn takeAway(at: At) void {
    inline for (things, 0..) |Known, index| if (at.thing == index) {
        const place = work.now.pool(Known).find(at) orelse return;
        place.is_taken = false;
        place.is_leaving = false;
    };
}

/// Nobody waits for the answer, but what went wrong should not go unnoticed.
fn notice(answer: anytype) void {
    const Given = @TypeOf(answer);
    const may_fail = comptime @typeInfo(Given) == .@"union" and @hasField(Given, "bad");
    if (may_fail) switch (answer) {
        .good => {},
        .bad => |why| core.complain(core.join(.{why})),
    };
}

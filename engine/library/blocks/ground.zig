//! Keeps the parts of the land at hand that somebody needs. `blocks.zig` in the engine's piece `blocks` says how it all works.
const std = @import("std");
const core = @import("core");
const engine = @import("engine");
const piece = @import("blocks");
const Crew = @import("crew").Crew;
const making = @import("making.zig");
const memory = @import("memory.zig");
const Plan = making.Plan;
const Key = piece.Key;
const lasting = std.heap.page_allocator;

/// Ready for the threads before they are asked again.
const max_jobs = 32;

/// One part for a thread to make.
const Job = struct {
    plan: Plan = undefined,
    key: Key = .none,
    changes: []const engine.Change = &.{},
    version: u32 = 0,
    part: *piece.Part = undefined,

    pub fn do(self: *Job) void {
        const mine = memory.begin();
        defer memory.end();
        making.make(self.part, self.plan, self.key, self.changes, mine);
    }
};

var plan: Plan = undefined;
var share: *piece.Share = undefined;
var crew: *Crew(Job) = undefined;
var is_there = false;
/// So many changes of the ledger are in the store's parts of level 0.
var taken: u32 = 0;

pub fn begin(wanted: Plan, is_new: bool) void {
    if (!is_there) crew = hire() catch @panic("there is no memory left");
    is_there = true;
    plan = wanted;
    share = &engine.shared.*.pieces.blocks;
    share.height = @intCast(plan.height);
    @memcpy(share.kinds[0..plan.kinds.len], plan.kinds);
    share.version += 1;
    share.wish_count = 0;
    share.store.clear();
    if (is_new) engine.shared.*.ledger.start(making.hashOf(plan));
    taken = count();
}

fn hire() !*Crew(Job) {
    memory.share();
    const thread_count = std.math.clamp((std.Thread.getCpuCount() catch 3) / 3, 1, 6);
    const new: *Crew(Job) = try .create(lasting, core.io.*, thread_count, max_jobs, .{});
    for (new.places) |*place| place.job.part = try lasting.create(piece.Part);
    return new;
}

/// With everything that was changed until now.
pub fn cells() piece.Cells {
    if (!is_there) return .{};
    takeChanges();
    var all = share.walls();
    all.make = makeNow;
    return all;
}

fn count() u32 {
    return @atomicLoad(u32, &engine.shared.*.ledger.change_count, .acquire);
}

fn takeChanges() void {
    const now = count();
    for (engine.shared.*.ledger.changes[taken..now], taken..) |change, number| {
        const spot: piece.Spot = @bitCast(change.at);
        const middle: Key = .at(0, spot.x, spot.z);
        for ([_]i28{ -1, 0, 1 }) |x| for ([_]i28{ -1, 0, 1 }) |z| changePart(middle.beside(x, z), change, @intCast(number));
    }
    taken = now;
}

/// If the block lies in this part, or at its edge, and the part does not have the change yet.
fn changePart(key: Key, change: engine.Change, number: u32) void {
    const spot: piece.Spot = @bitCast(change.at);
    const corner_x, const corner_z = key.corner();
    const x = spot.x - corner_x;
    const z = spot.z - corner_z;
    if (x < -1 or z < -1 or x > piece.wide or z > piece.wide) return;

    const place = share.store.find(key) orelse return;
    if (share.store.changes[place] > number) return;
    share.store.parts[place].put(x, z, spot.y, change.now);
    share.store.changes[place] = number + 1;
}

/// For somebody who cannot wait.
fn makeNow(key: Key) void {
    const place = share.store.place(key);
    making.make(&share.store.parts[place], plan, key, engine.shared.*.ledger.changes[0..taken], core.memory.*);
    share.store.changes[place] = taken;
}

/// Fetches what the threads have made, and tells them what to make next.
pub fn tend() void {
    if (!is_there) return;
    takeChanges();
    fetch();
    crew.takeBack();

    var urgency: u32 = 0;
    const store = &share.store;
    for (store.keys, store.used) |key, used| {
        const was_just_used = used == store.now and key.level == 0;
        if (!was_just_used) continue;
        for ([_]i28{ -1, 0, 1 }) |x| for ([_]i28{ -1, 0, 1 }) |z| want(.{ .key = key.beside(x, z) }, &urgency);
    }
    for (share.wishes[0..share.wish_count]) |wish| want(wish, &urgency);

    share.wish_count = 0;
    store.now += 1;
}

fn fetch() void {
    while (crew.finished()) |job| {
        defer crew.release(job);
        const is_known = isMade(.{ .key = job.key, .changes = @intCast(job.changes.len) });
        if (job.version != share.version or is_known) continue;

        const store = &share.store;
        const place = store.place(job.key);
        store.parts[place].copyFrom(job.part);
        store.changes[place] = @intCast(job.changes.len);
        // Nobody has walked there yet.
        store.used[place] = store.now - 1;
        if (job.key.level == 0) for (engine.shared.*.ledger.changes[job.changes.len..taken], job.changes.len..) |change, number| {
            changePart(job.key, change, @intCast(number));
        };
    }
}

fn isMade(wish: piece.Wish) bool {
    const place = share.store.find(wish.key) orelse return false;
    return share.store.changes[place] >= wish.changes;
}

fn want(wish: piece.Wish, urgency: *u32) void {
    if (isMade(wish) or isBeingMade(wish)) return;
    const job = crew.idle() orelse return;
    job.plan = plan;
    job.key = wish.key;
    job.changes = engine.shared.*.ledger.changes[0..taken];
    job.version = share.version;
    crew.give(job, urgency.*);
    urgency.* += 1;
}

fn isBeingMade(wish: piece.Wish) bool {
    var last: ?*const Job = null;
    while (crew.next(last)) |job| : (last = job) {
        if (job.key == wish.key and job.version == share.version and job.changes.len >= wish.changes) return true;
    }
    return false;
}

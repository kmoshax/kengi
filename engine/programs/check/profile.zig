//! Says which functions of a game program take its time. It has looked where the program was a thousand times a second.
const std = @import("std");
const Samples = @import("bridge").Samples;
const ElfFile = std.debug.ElfFile;

/// What takes less, in percent, is not worth a line.
const least = 2;
const most_lines = 32;
/// The function in which a game program does what the engine asks. Everywhere else it only waits.
const at_work = "native.match.run";

/// How often it was in there itself, and how often in something that it had called.
const Use = struct { itself: u32 = 0, with_calls: u32 = 0 };

pub fn write(gpa: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, who: []const u8, program: []const u8, samples: *const Samples) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const memory = arena.allocator();

    const file = try std.Io.Dir.cwd().openFile(io, program, .{});
    defer file.close(io);
    var elf: ElfFile = try .load(gpa, io, file, null, &.none);
    defer elf.deinit(gpa);

    var uses: std.StringArrayHashMapUnmanaged(Use) = .empty;
    var count: u32 = 0;
    for (samples.all()) |stack| {
        var names: [stack.addresses.len][]const u8 = undefined;
        const known = namesOf(gpa, &elf, &stack.addresses, &names);
        const work = for (known, 0..) |name, depth| {
            if (std.mem.eql(u8, name, at_work)) break known[0..depth];
        } else continue;

        count += 1;
        for (work, 0..) |name, depth| {
            const is_again = for (work[0..depth]) |other| {
                if (std.mem.eql(u8, other, name)) break true;
            } else false;
            const entry = try uses.getOrPutValue(memory, name, .{});
            if (depth == 0) entry.value_ptr.itself += 1;
            if (!is_again) entry.value_ptr.with_calls += 1;
        }
    }

    try out.print("{s} was at work in {d} of {d} looks. How much of that in each function, by itself and with what it calls:\n", .{ who, count, samples.all().len });
    uses.sort(MostFirst{ .uses = uses.values() });
    var lines: u32 = 0;
    for (uses.keys(), uses.values()) |name, use| {
        const share = percent(use.with_calls, count);
        if (share < least or lines == most_lines) break;
        try out.print("  {d:5.1} % {d:5.1} %  {s}\n", .{ percent(use.itself, count), share, name });
        lines += 1;
    }
}

const MostFirst = struct {
    uses: []const Use,

    pub fn lessThan(self: MostFirst, a: usize, b: usize) bool {
        return self.uses[a].with_calls > self.uses[b].with_calls;
    }
};

fn namesOf(gpa: std.mem.Allocator, elf: *ElfFile, addresses: []const u64, names: [][]const u8) [][]const u8 {
    for (addresses, names, 0..) |address, *name, depth| {
        if (address == 0) return names[0..depth];
        // Whoever called goes on after the call, which may be where the next function begins.
        const symbol = elf.searchSymtab(gpa, if (depth == 0) address else address - 1) catch return names[0..depth];
        name.* = plain(symbol.name orelse "somewhere");
    }
    return names;
}

/// `game.Sheep_mingle_389` is `Sheep_mingle` in the words of the game, and `slide.slide__func_214` is `slide.slide`.
fn plain(name: []const u8) []const u8 {
    const own = if (std.mem.startsWith(u8, name, "game.")) name["game.".len..] else name;
    var end = own.len;
    while (end > 0 and std.ascii.isDigit(own[end - 1])) end -= 1;
    if (end == own.len or end == 0 or own[end - 1] != '_') return own;
    const without = own[0 .. end - 1];
    for ([_][]const u8{ "__func", "__anon" }) |ending| if (std.mem.endsWith(u8, without, ending)) return without[0 .. without.len - ending.len];
    return without;
}

fn percent(part: u32, all: u32) f32 {
    return @as(f32, @floatFromInt(part)) * 100 / @as(f32, @floatFromInt(@max(1, all)));
}

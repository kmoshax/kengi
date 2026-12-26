//! What a function stands on while it runs. With another stack, others can go on in the middle of it.
const std = @import("std");
const page = std.heap.page_size_min;

/// Only what is used of it takes up memory.
const size = 256 * 1024;

pub const Stack = struct {
    /// Where it goes on.
    top: usize = undefined,
    memory: []align(page) u8 = &.{},

    const Begin = fn () callconv(.c) noreturn;

    /// Whoever has it lives at its upper end, in a field called `stack`. `begin` runs when somebody changes to it.
    pub fn new(comptime Owner: type, comptime begin: Begin) *Owner {
        const memory = std.posix.mmap(null, size, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .NORESERVE = true }, -1, 0) catch
            @panic("there is no memory left for another one who waits");
        // Whoever goes too deep stops here, before it reaches the memory of somebody else.
        if (std.posix.system.mprotect(memory.ptr, page, .{}) != 0) @panic("there is no memory left for another one who waits");

        const end = std.mem.alignBackward(usize, @intFromPtr(memory.ptr) + memory.len - @sizeOf(Owner), 16);
        const owner: *Owner = @ptrFromInt(end);
        owner.* = .{ .stack = .{ .top = prepare(end, begin), .memory = memory } };
        return owner;
    }

    pub fn giveBack(self: *Stack) void {
        std.posix.munmap(self.memory);
    }

    /// Goes on there. This one returns when somebody changes back.
    pub fn changeTo(self: *Stack, other: *Stack) void {
        change.*(&self.top, other.top);
    }
};

/// As if `begin` had been called, and had changed to somebody else at once.
fn prepare(end: usize, comptime begin: Stack.Begin) usize {
    const Kept = extern struct { registers: [6]usize = @splat(0), goes_on: *const Stack.Begin = begin, caller: usize = 0 };
    const kept: *Kept = @ptrFromInt(end - @sizeOf(Kept));
    kept.* = .{};
    return @intFromPtr(kept);
}

/// Everybody else goes on before this returns, and may change anything. Zig would see only a few registers change, and go on
/// with what it knew before. So it must not see what is called here.
const change: *volatile *const Change = &change_kept;
var change_kept: *const Change = @ptrCast(&changeRegisters);
const Change = fn (from: *usize, to: usize) callconv(.c) void;

/// Whoever calls a function expects that these registers stay as they are. Everything else is on the stack already.
fn changeRegisters() callconv(.naked) void {
    switch (@import("builtin").cpu.arch) {
        .x86_64 => asm volatile (
            \\ pushq %%rbp
            \\ pushq %%rbx
            \\ pushq %%r12
            \\ pushq %%r13
            \\ pushq %%r14
            \\ pushq %%r15
            \\ movq %%rsp, (%%rdi)
            \\ movq %%rsi, %%rsp
            \\ popq %%r15
            \\ popq %%r14
            \\ popq %%r13
            \\ popq %%r12
            \\ popq %%rbx
            \\ popq %%rbp
            \\ retq
        ),
        else => @compileError("nobody can wait for something slow on this computer yet"),
    }
}

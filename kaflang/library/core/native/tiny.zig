//! Numbers that are almost nothing count as nothing.
const std = @import("std");
const builtin = @import("builtin");

/// For a number that somebody wrote down. All others come from the processor.
pub fn orNothing(value: anytype) @TypeOf(value) {
    return if (@abs(value) < std.math.floatMin(@TypeOf(value))) 0 else value;
}

/// Processors take up to a hundred times as long with numbers below 2e-308, or 1e-38 in 32 bits. A sound that fades away and a speed that
/// dies down get there, and so does the place behind the three numbers of a `vec3`, where nobody ever wrote anything. Every thread says it
/// for itself, before its first number.
pub fn countAsNothing() void {
    switch (builtin.cpu.arch) {
        .x86_64 => {
            var control: u32 = undefined;
            asm volatile ("stmxcsr (%%rax)"
                :
                : [place] "{rax}" (&control),
                : .{ .memory = true });
            const results = 1 << 15;
            const what_is_given = 1 << 6;
            control |= results | what_is_given;
            asm volatile ("ldmxcsr (%%rax)"
                :
                : [place] "{rax}" (&control),
                : .{ .memory = true });
        },
        .aarch64 => {
            const control = asm ("mrs %[control], fpcr"
                : [control] "=r" (-> u64),
            );
            const both = 1 << 24;
            asm volatile ("msr fpcr, %[control]"
                :
                : [control] "r" (control | both),
            );
        },
        else => {},
    }
}

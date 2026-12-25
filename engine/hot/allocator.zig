//! An allocator of one side in the hands of the other. It is lent: nobody may keep it after the call. Alignments go in bytes.
const std = @import("std");
const Alignment = std.mem.Alignment;
const Allocator = std.mem.Allocator;

/// The allocator itself, which only its own side can look into.
const Owned = opaque {
    fn of(allocator: *const Allocator) *const Owned {
        return @ptrCast(allocator);
    }

    fn known(self: *const Owned) *const Allocator {
        return @ptrCast(@alignCast(self));
    }
};

pub const Lent = extern struct {
    owner: *const Owned,
    alloc: *const fn (*const Owned, usize, usize, usize) callconv(.c) ?[*]u8,
    resize: *const fn (*const Owned, [*]u8, usize, usize, usize, usize) callconv(.c) bool,
    remap: *const fn (*const Owned, [*]u8, usize, usize, usize, usize) callconv(.c) ?[*]u8,
    free: *const fn (*const Owned, [*]u8, usize, usize, usize) callconv(.c) void,

    /// On the side that owns it.
    pub fn of(owner: *const Allocator) Lent {
        return .{ .owner = .of(owner), .alloc = Owner.alloc, .resize = Owner.resize, .remap = Owner.remap, .free = Owner.free };
    }

    /// On the side that borrows it.
    pub fn allocator(self: *const Lent) Allocator {
        return .{ .ptr = @constCast(self), .vtable = &.{ .alloc = Borrower.alloc, .resize = Borrower.resize, .remap = Borrower.remap, .free = Borrower.free } };
    }
};

const Owner = struct {
    fn alloc(owner: *const Owned, len: usize, bytes: usize, from: usize) callconv(.c) ?[*]u8 {
        return owner.known().rawAlloc(len, .fromByteUnits(bytes), from);
    }

    fn resize(owner: *const Owned, memory: [*]u8, len: usize, bytes: usize, new: usize, from: usize) callconv(.c) bool {
        return owner.known().rawResize(memory[0..len], .fromByteUnits(bytes), new, from);
    }

    fn remap(owner: *const Owned, memory: [*]u8, len: usize, bytes: usize, new: usize, from: usize) callconv(.c) ?[*]u8 {
        return owner.known().rawRemap(memory[0..len], .fromByteUnits(bytes), new, from);
    }

    fn free(owner: *const Owned, memory: [*]u8, len: usize, bytes: usize, from: usize) callconv(.c) void {
        owner.known().rawFree(memory[0..len], .fromByteUnits(bytes), from);
    }
};

const Borrower = struct {
    fn lentTo(context: *anyopaque) *const Lent {
        return @ptrCast(@alignCast(context));
    }

    fn alloc(context: *anyopaque, len: usize, alignment: Alignment, from: usize) ?[*]u8 {
        const lent = lentTo(context);
        return lent.alloc(lent.owner, len, alignment.toByteUnits(), from);
    }

    fn resize(context: *anyopaque, memory: []u8, alignment: Alignment, new: usize, from: usize) bool {
        const lent = lentTo(context);
        return lent.resize(lent.owner, memory.ptr, memory.len, alignment.toByteUnits(), new, from);
    }

    fn remap(context: *anyopaque, memory: []u8, alignment: Alignment, new: usize, from: usize) ?[*]u8 {
        const lent = lentTo(context);
        return lent.remap(lent.owner, memory.ptr, memory.len, alignment.toByteUnits(), new, from);
    }

    fn free(context: *anyopaque, memory: []u8, alignment: Alignment, from: usize) void {
        const lent = lentTo(context);
        lent.free(lent.owner, memory.ptr, memory.len, alignment.toByteUnits(), from);
    }
};

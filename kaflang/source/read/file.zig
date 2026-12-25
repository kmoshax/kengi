//! Makes a tree out of the text of a file.
const std = @import("std");
const tree = @import("../tree.zig");
const items = @import("items.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const Source = @import("../source.zig").Source;
const Mistakes = @import("../source.zig").Mistakes;

/// Whatever is wrong is added to `mistakes`. One mistake does not hide those in the declarations after it.
pub fn read(arena: std.mem.Allocator, source: *const Source, mistakes: *Mistakes) error{OutOfMemory}!tree.File {
    var reader = Reader.ofAll(arena, source, mistakes) catch |failure| switch (failure) {
        error.Mistake => return .{ .imports = &.{}, .items = &.{} },
        error.OutOfMemory => return error.OutOfMemory,
    };
    return readWith(&reader);
}

pub fn readWith(reader: *Reader) error{OutOfMemory}!tree.File {
    var imports: std.ArrayList(tree.Import) = .empty;
    var declarations: std.ArrayList(tree.Item) = .empty;
    while (!reader.at(.end)) {
        readOne(reader, &imports, &declarations) catch |failure| switch (failure) {
            error.Mistake => reader.skipToNextItem(),
            error.OutOfMemory => return error.OutOfMemory,
        };
    }
    return .{ .imports = imports.items, .items = declarations.items };
}

fn readOne(reader: *Reader, imports: *std.ArrayList(tree.Import), declarations: *std.ArrayList(tree.Item)) Error!void {
    reader.start = reader.position;
    if (reader.at(.import)) {
        try imports.append(reader.arena, try items.import(reader));
    } else {
        try declarations.append(reader.arena, try items.item(reader));
    }
    if (!reader.at(.end) and !reader.now().first) return reader.fail("wanted a new line");
}

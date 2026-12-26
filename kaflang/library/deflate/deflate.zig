//! Zig knows the method. Here it only gets and gives lists of bytes.
const std = @import("std");
const core = @import("core");
const flate = std.compress.flate;
const Bytes = core.List(u8);
const Text = core.Text;
const Writer = std.Io.Writer;

pub fn pack(bytes: Bytes, form: anytype) Bytes {
    // The smallest that Zig can begin with.
    var packed_: Writer.Allocating = Writer.Allocating.initCapacity(core.lasting, 64) catch noMemory();
    defer packed_.deinit();
    const window = core.lasting.create([flate.max_window_len]u8) catch noMemory();
    defer core.lasting.destroy(window);
    const packing = core.lasting.create(flate.Compress) catch noMemory();
    defer core.lasting.destroy(packing);

    packing.* = flate.Compress.init(&packed_.writer, window, containerOf(form), .default) catch noMemory();
    packing.writer.writeAll(bytes.items) catch noMemory();
    packing.finish() catch noMemory();
    return .of(packed_.written());
}

pub fn unpack(bytes: Bytes, form: anytype, at_most: ?i64) core.Result(Bytes, Text) {
    var whole: Writer.Allocating = .init(core.lasting);
    defer whole.deinit();
    const limit: usize = if (at_most) |count| @intCast(@max(count, 0)) else std.math.maxInt(usize);

    unpackInto(&whole, bytes.items, containerOf(form), limit) catch |why| return .{ .bad = sentence(why, limit) };
    return .{ .good = .of(whole.written()) };
}

const Error = error{ TooMany, EndsTooEarly, Changed, Broken };

fn unpackInto(whole: *Writer.Allocating, bytes: []const u8, container: flate.Container, limit: usize) Error!void {
    var from: std.Io.Reader = .fixed(bytes);
    var unpacking: flate.Decompress = .init(&from, container, &.{});
    while (true) {
        const room = limit - whole.written().len;
        // One more than there may be shows that there are too many.
        const count = unpacking.reader.stream(&whole.writer, .limited(room +| 1)) catch |why| switch (why) {
            error.EndOfStream => break,
            error.WriteFailed => noMemory(),
            error.ReadFailed => return if (unpacking.err.? == error.EndOfStream) error.EndsTooEarly else error.Broken,
        };
        if (count > room) return error.TooMany;
    }
    if (!isUnchanged(unpacking.container_metadata, whole.written())) return error.Changed;
}

/// Zig reads what stands behind the bytes, and leaves it to us to compare it.
fn isUnchanged(metadata: flate.Container.Metadata, bytes: []const u8) bool {
    return switch (metadata) {
        .raw => true,
        .zlib => |zlib| zlib.adler == std.hash.Adler32.hash(bytes),
        .gzip => |gzip| gzip.crc == std.hash.Crc32.hash(bytes) and gzip.count == @as(u32, @truncate(bytes.len)),
    };
}

fn sentence(why: Error, limit: usize) Text {
    return switch (why) {
        error.TooMany => core.join(.{ Text.fixed("there are more than "), @as(i64, @intCast(limit)), Text.fixed(" bytes in there") }),
        error.EndsTooEarly => .fixed("the packed bytes end too early"),
        error.Changed => .fixed("something has changed on the way, because the sum of the bytes is another"),
        error.Broken => .fixed("these bytes are not packed like that"),
    };
}

fn containerOf(form: anytype) flate.Container {
    return switch (form) {
        .bare => .raw,
        .zlib => .zlib,
        .gzip => .gzip,
    };
}

fn noMemory() noreturn {
    @panic("there is no memory left");
}

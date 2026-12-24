//! What can be asked for on the command line.
const std = @import("std");
const net = @import("network");
const pack = @import("scene");
const Camera = @import("bridge").Camera;
const Model = @import("characters").Model;

pub const help =
    \\kengi play              start a match and join it
    \\kengi serve             run a match without a window
    \\kengi join <address>    join a match on another computer
    \\kengi check             play by itself without a window, then report
    \\
    \\  --game <file>  --shaders <file>    what to run
    \\  --map <file>                       a .kengi map to play in
    \\  --characters <files>               .vrm files with commas between
    \\  --port <n>     --bots <n>          the match
    \\  --gpu <name>   --size <w>x<h>      the picture, and --fast to not wait for the screen
    \\  --delay <ms>   --loss <percent>    pretend to have a bad connection (delay counts both ways)
    \\  --clock <seconds>                  start at another time of the game's day
    \\  --seconds <n>  --picture <file>    for check, and --eye <x,y,z,yaw,pitch> to look from a fixed place
    \\  --pose <name>                      with --eye, line up every character there: stand, back, run, hold, bend, fall,
    \\                                     lie, or an expression. With commas between, each gets a picture of its own
    \\
;

pub const Options = struct {
    mode: enum { play, serve, join, check },
    address: []const u8 = "127.0.0.1",
    game: []const u8 = "",
    shaders: []const u8 = "",
    map: []const u8 = "",
    world: ?pack.Map = null,
    characters: []const u8 = "",
    /// Read from those files, wherever there is a picture to draw.
    models: []const Model = &.{},
    port: u16 = net.default_port,
    bots: u32 = 0,
    gpu: []const u8 = "",
    width: u32 = 1920,
    height: u32 = 1080,
    fast: bool = false,
    delay: f32 = 0,
    loss: f32 = 0,
    seconds: f32 = 8,
    /// Seconds added to the game's clock, to look at another time of day.
    clock: f32 = 0,
    picture: []const u8 = "",
    eye: ?Camera = null,
    pose: []const u8 = "",

    pub fn read(args: []const [:0]const u8) !Options {
        if (args.len < 2) return error.Help;
        var o: Options = .{ .mode = std.meta.stringToEnum(@FieldType(Options, "mode"), args[1]) orelse return error.Help };
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            const a = args[i];
            if (!std.mem.startsWith(u8, a, "--")) {
                o.address = a;
                continue;
            }
            if (std.mem.eql(u8, a, "--fast")) {
                o.fast = true;
                continue;
            }
            i += 1;
            if (i == args.len) return error.Help;
            const v = args[i];
            if (std.mem.eql(u8, a, "--size")) {
                const x = std.mem.findScalar(u8, v, 'x') orelse return error.Help;
                o.width = try std.fmt.parseInt(u32, v[0..x], 10);
                o.height = try std.fmt.parseInt(u32, v[x + 1 ..], 10);
                continue;
            }
            if (std.mem.eql(u8, a, "--eye")) {
                var n: [5]f32 = @splat(0);
                var parts = std.mem.splitScalar(u8, v, ',');
                for (&n) |*x| x.* = try std.fmt.parseFloat(f32, parts.next() orelse break);
                o.eye = .{ .position = n[0..3].*, .yaw = n[3], .pitch = n[4] };
                continue;
            }
            inline for (.{
                "game",
                "shaders",
                "map",
                "characters",
                "port",
                "bots",
                "gpu",
                "delay",
                "loss",
                "seconds",
                "clock",
                "picture",
                "pose",
            }) |name| {
                if (std.mem.eql(u8, a[2..], name)) {
                    const T = @FieldType(Options, name);
                    @field(o, name) = switch (@typeInfo(T)) {
                        .int => try std.fmt.parseInt(T, v, 10),
                        .float => try std.fmt.parseFloat(T, v),
                        else => v,
                    };
                    break;
                }
            } else return error.Help;
        }
        return o;
    }
    pub fn characterFiles(o: Options) std.mem.TokenIterator(u8, .scalar) {
        return std.mem.tokenizeScalar(u8, o.characters, ',');
    }
    pub fn characterCount(o: Options) u32 {
        var files = o.characterFiles();
        var count: u32 = 0;
        while (files.next()) |_| count += 1;
        return count;
    }
    pub fn spoil(o: Options, wire: *net.Wire) void {
        wire.delay = o.delay / 2;
        wire.loss = o.loss / 100;
    }
};

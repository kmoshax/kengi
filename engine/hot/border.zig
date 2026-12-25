//! Both sides of the border around one hot function.
const std = @import("std");
const crossing = @import("crossing.zig");
const Lent = @import("allocator.zig").Lent;
const Allocator = std.mem.Allocator;

pub fn Border(comptime name: []const u8, comptime now: anytype) type {
    const known = @typeInfo(@TypeOf(now)).@"fn";
    if (known.is_generic) @compileError(name ++ " has a parameter without a type, so it cannot be compiled apart");
    const types = known.param_types;
    const Result = known.return_type.?;
    const Answer = crossing.Answer(Result);

    const Arguments = @Tuple(&crossingTypes(types));
    const full_name = name ++ " " ++ crossing.layoutOf(name, &.{ Arguments, Answer });

    return struct {
        const outside = @extern(*const fn (*const Arguments, *Answer) callconv(.c) void, .{ .name = full_name });

        /// On the side of the fast part, for whoever asks from outside.
        pub fn open() void {
            @export(&enter, .{ .name = full_name });
        }

        fn enter(given: *const Arguments, answer: *Answer) callconv(.c) void {
            var arguments: @Tuple(&plain(types)) = undefined;
            inline for (types, 0..) |Known, i| arguments[i] = if (Known.? == Allocator) given[i].allocator() else given[i];
            answer.* = .of(@call(.always_inline, now, arguments));
        }

        fn ask(arguments: @Tuple(&plain(types))) Result {
            var lent: [types.len]Lent = undefined;
            var given: Arguments = undefined;
            inline for (types, 0..) |Known, i| {
                if (Known.? == Allocator) {
                    lent[i] = .of(&arguments[i]);
                    given[i] = &lent[i];
                } else given[i] = arguments[i];
            }
            var answer: Answer = undefined;
            outside(&given, &answer);
            return answer.result();
        }

        /// The same as `now`, as far as anybody who calls it can tell.
        pub const callable = switch (types.len) {
            0 => struct {
                fn call() Result {
                    return ask(.{});
                }
            },
            1 => struct {
                fn call(a: types[0].?) Result {
                    return ask(.{a});
                }
            },
            2 => struct {
                fn call(a: types[0].?, b: types[1].?) Result {
                    return ask(.{ a, b });
                }
            },
            3 => struct {
                fn call(a: types[0].?, b: types[1].?, c: types[2].?) Result {
                    return ask(.{ a, b, c });
                }
            },
            4 => struct {
                fn call(a: types[0].?, b: types[1].?, c: types[2].?, d: types[3].?) Result {
                    return ask(.{ a, b, c, d });
                }
            },
            5 => struct {
                fn call(a: types[0].?, b: types[1].?, c: types[2].?, d: types[3].?, e: types[4].?) Result {
                    return ask(.{ a, b, c, d, e });
                }
            },
            6 => struct {
                fn call(a: types[0].?, b: types[1].?, c: types[2].?, d: types[3].?, e: types[4].?, f: types[5].?) Result {
                    return ask(.{ a, b, c, d, e, f });
                }
            },
            else => @compileError(name ++ " has more than 6 parameters"),
        }.call;
    };
}

fn crossingTypes(comptime types: []const ?type) [types.len]type {
    var all: [types.len]type = undefined;
    for (types, &all) |known, *to| to.* = if (known.? == Allocator) *const Lent else known.?;
    return all;
}

fn plain(comptime types: []const ?type) [types.len]type {
    var all: [types.len]type = undefined;
    for (types, &all) |known, *to| to.* = known.?;
    return all;
}

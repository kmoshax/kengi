//! What version 1.0 of VRM adds to a glTF file.
const std = @import("std");
const TextureUse = @import("gltf.zig").TextureUse;

pub const Person = struct {
    specVersion: []const u8 = "",
    humanoid: struct { humanBones: std.json.ArrayHashMap(struct { node: u32 }) },
    firstPerson: struct {
        meshAnnotations: []const struct { node: u32, type: View = .auto } = &.{},
    } = .{},
    lookAt: LookAt = .{},
    expressions: struct {
        preset: std.json.ArrayHashMap(Expression) = .{},
        custom: std.json.ArrayHashMap(Expression) = .{},
    } = .{},

    pub const View = enum { auto, both, thirdPersonOnly, firstPersonOnly };
};

pub const LookAt = struct {
    type: enum { bone, expression } = .bone,
    rangeMapHorizontalInner: Range = .{},
    rangeMapHorizontalOuter: Range = .{},
    rangeMapVerticalDown: Range = .{},
    rangeMapVerticalUp: Range = .{},

    pub const Range = struct { inputMaxValue: f32 = 90, outputScale: f32 = 10 };
};

pub const Expression = struct {
    /// How much of a target of a mesh it takes.
    pub const Bind = struct { node: u32, index: u32, weight: f32 };

    morphTargetBinds: []const Bind = &.{},
    materialColorBinds: []const struct { material: u32, type: ColorKind, targetValue: [4]f32 } = &.{},
    textureTransformBinds: []const struct {
        material: u32,
        offset: [2]f32 = .{ 0, 0 },
        scale: [2]f32 = .{ 1, 1 },
    } = &.{},
    isBinary: bool = false,
    overrideBlink: Override = .none,
    overrideLookAt: Override = .none,
    overrideMouth: Override = .none,

    pub const ColorKind = enum { color, emissionColor, shadeColor, matcapColor, rimColor, outlineColor };
    pub const Override = enum { none, block, blend };
};

pub const Toon = struct {
    transparentWithZWrite: bool = false,
    renderQueueOffsetNumber: i32 = 0,
    shadeColorFactor: [3]f32 = .{ 1, 1, 1 },
    shadeMultiplyTexture: ?TextureUse = null,
    shadingShiftFactor: f32 = 0,
    shadingShiftTexture: ?struct { index: u32, scale: f32 = 1 } = null,
    shadingToonyFactor: f32 = 0.9,
    giEqualizationFactor: f32 = 0.9,
    matcapFactor: [3]f32 = .{ 1, 1, 1 },
    matcapTexture: ?TextureUse = null,
    parametricRimColorFactor: [3]f32 = .{ 0, 0, 0 },
    parametricRimFresnelPowerFactor: f32 = 5,
    parametricRimLiftFactor: f32 = 0,
    rimMultiplyTexture: ?TextureUse = null,
    rimLightingMixFactor: f32 = 1,
    outlineWidthMode: enum { none, worldCoordinates, screenCoordinates } = .none,
    outlineWidthFactor: f32 = 0,
    outlineWidthMultiplyTexture: ?TextureUse = null,
    outlineColorFactor: [3]f32 = .{ 0, 0, 0 },
    outlineLightingMixFactor: f32 = 1,
    uvAnimationMaskTexture: ?TextureUse = null,
    uvAnimationScrollXSpeedFactor: f32 = 0,
    uvAnimationScrollYSpeedFactor: f32 = 0,
    uvAnimationRotationSpeedFactor: f32 = 0,
};

pub const Springs = struct {
    colliders: []const struct {
        node: u32,
        shape: struct {
            sphere: ?struct { offset: [3]f32 = .{ 0, 0, 0 }, radius: f32 = 0 } = null,
            capsule: ?struct { offset: [3]f32 = .{ 0, 0, 0 }, tail: [3]f32 = .{ 0, 0, 0 }, radius: f32 = 0 } = null,
        },
    } = &.{},
    colliderGroups: []const struct { colliders: []const u32 } = &.{},
    springs: []const struct {
        joints: []const struct {
            node: u32,
            hitRadius: f32 = 0,
            stiffness: f32 = 1,
            gravityPower: f32 = 0,
            gravityDir: [3]f32 = .{ 0, -1, 0 },
            dragForce: f32 = 0.5,
        },
        colliderGroups: []const u32 = &.{},
    } = &.{},
};

pub const NodeConstraint = struct {
    constraint: struct {
        roll: ?struct { source: u32, rollAxis: enum { X, Y, Z }, weight: f32 = 1 } = null,
        aim: ?struct { source: u32, aimAxis: AimAxis, weight: f32 = 1 } = null,
        rotation: ?struct { source: u32, weight: f32 = 1 } = null,
    },

    pub const AimAxis = enum { PositiveX, NegativeX, PositiveY, NegativeY, PositiveZ, NegativeZ };
};

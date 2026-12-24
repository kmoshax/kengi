//! What version 0.x of VRM adds to a glTF file. Where it has no number for something it writes -1.

pub const Person = struct {
    humanoid: struct { humanBones: []const struct { bone: []const u8, node: u32 } },
    firstPerson: Looking = .{},
    blendShapeMaster: struct { blendShapeGroups: []const Expression = &.{} } = .{},
    secondaryAnimation: Swinging = .{},
    materialProperties: []const Toon = &.{},
};

pub const Looking = struct {
    meshAnnotations: []const struct { mesh: u32, firstPersonFlag: View = .Auto } = &.{},
    lookAtTypeName: enum { Bone, BlendShape } = .Bone,
    lookAtHorizontalInner: Curve = .{},
    lookAtHorizontalOuter: Curve = .{},
    lookAtVerticalDown: Curve = .{},
    lookAtVerticalUp: Curve = .{},

    pub const View = enum { Auto, Both, ThirdPersonOnly, FirstPersonOnly };
    pub const Curve = struct { xRange: f32 = 90, yRange: f32 = 10 };
};

pub const Expression = struct {
    name: []const u8 = "",
    presetName: []const u8 = "unknown",
    binds: []const struct { mesh: u32, index: u32, weight: f32 } = &.{},
    isBinary: bool = false,
};

pub const Swinging = struct {
    boneGroups: []const struct {
        /// The files spell it this way.
        stiffiness: f32 = 1,
        gravityPower: f32 = 0,
        gravityDir: Vector = .{ .y = -1 },
        dragForce: f32 = 0.5,
        hitRadius: f32 = 0,
        bones: []const u32 = &.{},
        colliderGroups: []const u32 = &.{},
    } = &.{},
    colliderGroups: []const struct {
        node: u32,
        colliders: []const struct { offset: Vector = .{}, radius: f32 = 0 } = &.{},
    } = &.{},

    pub const Vector = struct { x: f32 = 0, y: f32 = 0, z: f32 = 0 };
};

/// A Unity material, with the names that Unity gives everything.
pub const Toon = struct {
    shader: []const u8 = "",
    renderQueue: i32 = 3000,
    floatProperties: struct {
        _ShadeShift: f32 = 0,
        _ShadeToony: f32 = 0.9,
        _BlendMode: f32 = 0,
        _Cutoff: f32 = 0.5,
        _CullMode: f32 = 2,
        _BumpScale: f32 = 1,
        _IndirectLightIntensity: f32 = 0.1,
        _RimFresnelPower: f32 = 1,
        _RimLift: f32 = 0,
        _RimLightingMix: f32 = 0,
        _OutlineColorMode: f32 = 0,
        _OutlineLightingMix: f32 = 1,
        _OutlineWidthMode: f32 = 0,
        _OutlineWidth: f32 = 0,
        _UvAnimScrollX: f32 = 0,
        _UvAnimScrollY: f32 = 0,
        _UvAnimRotation: f32 = 0,
    } = .{},
    vectorProperties: struct {
        _Color: [4]f32 = .{ 1, 1, 1, 1 },
        _ShadeColor: [4]f32 = .{ 1, 1, 1, 1 },
        _EmissionColor: [4]f32 = .{ 0, 0, 0, 1 },
        _RimColor: [4]f32 = .{ 0, 0, 0, 1 },
        _OutlineColor: [4]f32 = .{ 1, 1, 1, 1 },
        /// Where the pictures start, and how large they are.
        _MainTex: [4]f32 = .{ 0, 0, 1, 1 },
    } = .{},
    textureProperties: struct {
        _MainTex: ?u32 = null,
        _ShadeTexture: ?u32 = null,
        _BumpMap: ?u32 = null,
        _EmissionMap: ?u32 = null,
        _SphereAdd: ?u32 = null,
        _RimTexture: ?u32 = null,
        _OutlineWidthTexture: ?u32 = null,
        _UvAnimMaskTexture: ?u32 = null,
    } = .{},
};

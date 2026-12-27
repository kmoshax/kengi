//! Every kind of material as an MToon 1.0 one.
const std = @import("std");
const Material = @import("people").layout.Toon;
const gltf = @import("gltf.zig");
const vrm0 = @import("vrm0.zig");
const vrm1 = @import("vrm1.zig");
const Pictures = @import("pictures.zig").Pictures;
const Scan = @import("people").parts.Scan;
const shaders = @import("shaders");

pub const Materials = struct { toons: []const Material, scans: []const Scan };

pub fn read(
    arena: std.mem.Allocator,
    scratch: std.mem.Allocator,
    document: gltf.Document,
    version: gltf.Version,
    pictures: *Pictures,
) !Materials {
    const from = document.description.materials;
    const all = try arena.alloc(Material, from.len);
    var scans: std.ArrayList(Scan) = .empty;

    for (from, all, 0..) |material, *out, i| {
        out.* = try plain(material, pictures, scratch);
        if (material.extensions.KENGI_tissue) |made_of| {
            out.mode.tissue = made_of.tissue;
            out.stuff = .{ .tint = linear(made_of.color), .kind = made_of.surface };
            if (made_of.map) |map| out.base_map = try pictures.number(scratch, map.index, .numbers);
            if (made_of.hands) |map| {
                const area = map.extensions.KHR_texture_transform;
                out.hands_map = try pictures.number(scratch, map.index, .numbers);
                out.uv = area.offset ++ area.scale;
            }
            if (made_of.scan) |scan| out.stuff.kind = @fromBackingInt(@intCast(shaders.first_scan + try numberOf(arena, &scans, scan)));
        }
        if (material.extensions.VRMC_materials_mtoon) |toon| {
            try addToon1(out, toon, pictures, scratch);
        } else if (toonOfVersion0(version, i)) |toon| {
            try addToon0(out, toon, pictures, scratch);
        } else if (material.extensions.KHR_materials_unlit != null) {
            out.shade = out.base[0..3].*;
        }
    }
    return .{ .toons = all, .scans = scans.items };
}

/// Its place in the list, where each one stands once.
fn numberOf(arena: std.mem.Allocator, scans: *std.ArrayList(Scan), wanted: Scan) !usize {
    for (scans.items, 0..) |scan, number| if (scan.wide == wanted.wide and std.mem.eql(u8, scan.name, wanted.name)) return number;
    try scans.append(arena, .{ .name = try arena.dupe(u8, wanted.name), .wide = wanted.wide });
    return scans.items.len - 1;
}

fn toonOfVersion0(version: gltf.Version, index: usize) ?vrm0.Toon {
    const toons = switch (version) {
        .zero => |person| person.materialProperties,
        .one => return null,
    };
    if (index >= toons.len or !std.mem.eql(u8, toons[index].shader, "VRM/MToon")) return null;
    return toons[index];
}

fn plain(from: gltf.Material, pictures: *Pictures, scratch: std.mem.Allocator) !Material {
    const base = from.pbrMetallicRoughness;
    const area: gltf.TextureArea = if (base.baseColorTexture) |use| use.extensions.KHR_texture_transform else .{};

    var emissive = from.emissiveFactor;
    for (&emissive) |*channel| channel.* *= from.extensions.KHR_materials_emissive_strength.emissiveStrength;

    return .{
        .base = base.baseColorFactor,
        .shade = .{ 1, 1, 1 },
        .shift = 0,
        .emissive = emissive,
        .toony = 0.9,
        .rim = .{ 0, 0, 0 },
        .rim_power = 5,
        .matcap = .{ 0, 0, 0 },
        .rim_lift = 0,
        .outline = .{ 0, 0, 0 },
        .outline_width = 0,
        .rim_mix = 1,
        .outline_mix = 1,
        .even = 0.9,
        .cutoff = if (from.alphaMode == .MASK) from.alphaCutoff else 0,
        .scroll = .{ 0, 0, 0 },
        .bump = if (from.normalTexture) |use| use.scale else 1,
        .uv = area.offset ++ area.scale,
        .base_map = try pictures.number(scratch, indexOf(base.baseColorTexture), .colors),
        .shade_map = -1,
        .normal_map = try pictures.number(scratch, indexOf(from.normalTexture), .numbers),
        .emissive_map = try pictures.number(scratch, indexOf(from.emissiveTexture), .colors),
        .matcap_map = -1,
        .rim_map = -1,
        .shift_map = -1,
        .width_map = -1,
        .scroll_map = -1,
        .hands_map = -1,
        .shift_scale = 1,
        .mode = .{
            .see = switch (from.alphaMode) {
                .OPAQUE => .solid,
                .MASK => .cut_out,
                .BLEND => .clear,
            },
            .both_sides = from.doubleSided,
            .writes_depth = from.alphaMode != .BLEND,
            .tissue = .none,
            .line = 0,
        },
        .queue = 0,
        .stuff = .{ .tint = .{ 1, 1, 1 }, .kind = .plaster },
    };
}

fn indexOf(texture: anytype) ?u32 {
    return if (texture) |use| use.index else null;
}

fn addToon1(out: *Material, from: vrm1.Toon, pictures: *Pictures, scratch: std.mem.Allocator) !void {
    out.shade = from.shadeColorFactor;
    out.shade_map = try pictures.number(scratch, indexOf(from.shadeMultiplyTexture), .colors);
    out.shift = from.shadingShiftFactor;
    out.shift_map = try pictures.number(scratch, indexOf(from.shadingShiftTexture), .numbers);
    out.shift_scale = if (from.shadingShiftTexture) |use| use.scale else 1;
    out.toony = from.shadingToonyFactor;
    out.even = from.giEqualizationFactor;

    out.rim = from.parametricRimColorFactor;
    out.rim_power = from.parametricRimFresnelPowerFactor;
    out.rim_lift = from.parametricRimLiftFactor;
    out.rim_mix = from.rimLightingMixFactor;
    out.rim_map = try pictures.number(scratch, indexOf(from.rimMultiplyTexture), .colors);
    out.matcap_map = try pictures.number(scratch, indexOf(from.matcapTexture), .colors);
    if (out.matcap_map >= 0) out.matcap = from.matcapFactor;

    out.outline = from.outlineColorFactor;
    out.outline_width = from.outlineWidthFactor;
    out.outline_mix = from.outlineLightingMixFactor;
    out.width_map = try pictures.number(scratch, indexOf(from.outlineWidthMultiplyTexture), .numbers);

    out.scroll = .{ from.uvAnimationScrollXSpeedFactor, from.uvAnimationScrollYSpeedFactor, from.uvAnimationRotationSpeedFactor };
    out.scroll_map = try pictures.number(scratch, indexOf(from.uvAnimationMaskTexture), .numbers);

    out.queue = from.renderQueueOffsetNumber;
    out.mode.writes_depth = out.mode.writes_depth or from.transparentWithZWrite;
    out.mode.line = switch (from.outlineWidthMode) {
        .none => 0,
        .worldCoordinates => 1,
        .screenCoordinates => 2,
    };
}

/// Version 0 kept colors the way screens show them, and measured the edge of the shade differently.
fn addToon0(out: *Material, from: vrm0.Toon, pictures: *Pictures, scratch: std.mem.Allocator) !void {
    const numbers = from.floatProperties;
    const colors = from.vectorProperties;
    const maps = from.textureProperties;

    const shade_begin = numbers._ShadeShift;
    const shade_end = 1 + (shade_begin - 1) * numbers._ShadeToony;
    out.shift = std.math.clamp(-(shade_begin + shade_end) / 2, -1, 1);
    out.toony = std.math.clamp((2 - (shade_end - shade_begin)) / 2, 0, 1);
    out.even = std.math.clamp(1 - numbers._IndirectLightIntensity, 0, 1);

    out.base = linear(colors._Color[0..3].*) ++ .{colors._Color[3]};
    out.base_map = try pictures.number(scratch, maps._MainTex, .colors);
    out.shade = linear(colors._ShadeColor[0..3].*);
    out.shade_map = try pictures.number(scratch, maps._ShadeTexture, .colors);
    out.emissive = colors._EmissionColor[0..3].*;
    out.emissive_map = try pictures.number(scratch, maps._EmissionMap, .colors);
    out.normal_map = try pictures.number(scratch, maps._BumpMap, .numbers);
    out.bump = numbers._BumpScale;

    out.rim = linear(colors._RimColor[0..3].*);
    out.rim_power = numbers._RimFresnelPower;
    out.rim_lift = numbers._RimLift;
    out.rim_mix = numbers._RimLightingMix;
    out.rim_map = try pictures.number(scratch, maps._RimTexture, .colors);
    out.matcap_map = try pictures.number(scratch, maps._SphereAdd, .colors);
    out.matcap = if (out.matcap_map >= 0) .{ 1, 1, 1 } else .{ 0, 0, 0 };

    out.outline = linear(colors._OutlineColor[0..3].*);
    out.outline_mix = if (numbers._OutlineColorMode != 0) numbers._OutlineLightingMix else 0;
    out.width_map = try pictures.number(scratch, maps._OutlineWidthTexture, .numbers);

    out.scroll = .{ numbers._UvAnimScrollX, -numbers._UvAnimScrollY, numbers._UvAnimRotation * 2 * std.math.pi };
    out.scroll_map = try pictures.number(scratch, maps._UvAnimMaskTexture, .numbers);
    const left, const bottom, const width, const height = colors._MainTex;
    out.uv = .{ left, 1 - bottom - height, width, height };

    out.queue = from.renderQueue -| 3000;
    setMode0(out, from);
}

fn setMode0(out: *Material, from: vrm0.Toon) void {
    const numbers = from.floatProperties;
    const wide_in_world = numbers._OutlineWidthMode == 1;
    const wide_on_screen = numbers._OutlineWidthMode == 2;
    out.outline_width = numbers._OutlineWidth * @as(f32, if (wide_on_screen) 0.005 else 0.01);

    const cut_out = numbers._BlendMode == 1;
    const clear = numbers._BlendMode >= 2;
    const clear_without_depth = numbers._BlendMode == 2;
    out.cutoff = if (cut_out) numbers._Cutoff else 0;
    out.mode = .{
        .see = if (clear) .clear else if (cut_out) .cut_out else .solid,
        .both_sides = numbers._CullMode == 0,
        .writes_depth = !clear_without_depth,
        .tissue = .none,
        .line = if (wide_in_world) 1 else if (wide_on_screen) 2 else 0,
    };
}

fn linear(color: [3]f32) [3]f32 {
    var out: [3]f32 = undefined;
    for (color, &out) |shown, *value| {
        value.* = if (shown <= 0.04045) shown / 12.92 else std.math.pow(f32, (shown + 0.055) / 1.055, 2.4);
    }
    return out;
}

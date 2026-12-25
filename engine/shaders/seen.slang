// What a piece tells about something solid. It never lights it: light comes later, once for each pixel, from `lit.slang`.
__exported import surfaces;

struct Seen {
    float3 color;
    /// With 1 it mirrors nothing at all.
    float rough;
    float3 normal;
    /// One of `Nature`.
    uint nature = plain;
    /// How much of something plain is metal, or how much of the light goes through something thin.
    float share = 0;
    /// How much of the light from around, and of the sun, comes past what is too small for the shadow maps.
    float open = 1;
    float sun = 1;
    /// How far it moved by itself since the last picture, as a part of the screen. `moving.slang` knows it.
    float2 moved = 0;
};

Seen seenOf(Surface surface, float3 normal, float open) {
    return { surface.color, surface.rough, normal, plain, surface.metal, open, 1 };
}

/// The same in as few numbers as possible, for `Drawing.pixel` of something solid.
struct Told {
    float4 color : SV_Target0;
    float4 nature : SV_Target1;
    float2 facing : SV_Target2;
    float2 moved : SV_Target3;
};

/// Something that lights itself, with `shines`.
struct Shining {
    Told told;
    float4 light : SV_Target4;
};

/// What lies on something solid, with `stains`. The last number of each is how much it hides.
struct Stain {
    float4 color : SV_Target0;
    float4 nature : SV_Target1;
    float4 facing : SV_Target2;
};

/// Something clear that moves with `Drawing.moves`. Whoever looks through it sees what it did, and not what is behind it.
struct Clear {
    float4 light : SV_Target0;
    float4 moved : SV_Target1;
};

/// As long as it hides less than half, what is behind it counts.
Clear clearOf(float4 light, float2 moved) {
    return { light, float4(moved, 0, light.a > 0.5 ? 1 : 0) };
}

/// A direction as a place on a square: the lower half of an octahedron is folded over the upper one.
float2 folded(float3 direction) {
    direction /= abs(direction.x) + abs(direction.y) + abs(direction.z);
    float2 turned = (1 - abs(direction.yx)) * select(direction.xy >= 0, float2(1), float2(-1));
    return direction.z >= 0 ? direction.xy : turned;
}

float3 unfolded(float2 place) {
    float3 direction = float3(place, 1 - abs(place.x) - abs(place.y));
    float under = saturate(-direction.z);
    direction.xy += select(direction.xy >= 0, float2(-under), float2(under));
    return normalize(direction);
}

/// Where the normal turns within a pixel, what is mirrored spreads as on something rougher, and does not glitter (Yusuke Tokuyoshi and
/// Anton Kaplanyan, "Stable Geometric Specular Antialiasing with Projected-Space NDF Filtering", 2021).
float roughAcrossPixel(float rough, float3 normal) {
    static const float pixel_filter = 0.318;
    static const float most = 0.18;

    float3 to_right = ddx(normal);
    float3 to_below = ddy(normal);
    float turns = min(pixel_filter * (dot(to_right, to_right) + dot(to_below, to_below)), most);
    float alpha = rough * rough;
    return pow(saturate(alpha * alpha + turns), 0.25);
}

/// Only while drawing pixels.
Told told(Seen seen) {
    Told out;
    out.color = float4(seen.color, roughAcrossPixel(seen.rough, seen.normal));
    out.nature = float4(seen.nature / 255.0, seen.share, seen.open, seen.sun);
    out.facing = folded(seen.normal);
    out.moved = seen.moved;
    return out;
}

/// For pixels that send no light among others that do.
Shining onlyLit(Seen seen) {
    return { told(seen), float4(0) };
}

/// `light` is what it sends to the eye, without the haze in front of it. `from_around` is the part of it, from 0 to 1, that came from
/// everywhere: only that gets less in corners. `moved` is as in `Seen`.
Shining sending(float3 light, float3 normal, float from_around, float2 moved) {
    return { { float4(0), float4(shining / 255.0, from_around, 1, 1), folded(normal), moved }, float4(light, 1) };
}

Stain stainOf(float3 color, float3 normal, float open, float hides) {
    return { float4(color, hides), float4(0, 0, open, hides), float4(folded(normal), 0, hides) };
}

/// What was told about a pixel.
Seen seenAt(int2 pixel) {
    int3 at = int3(pixel, 0);
    float4 color = textures[color_read].Load(at);
    float4 nature = textures[nature_read].Load(at);
    float3 normal = unfolded(textures[facing_read].Load(at).xy);
    return { color.rgb, color.a, normal, uint(nature.r * 255 + 0.5), nature.g, nature.b, nature.a };
}

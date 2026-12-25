// Light on something thin that grows, and through it.
import lit;

/// What a leaf or a blade gives back of the light, and what it lets through to its other side.
struct Tissue {
    float3 color;
    float3 through;
    float rough;
};

/// What is green lets through light that is a little more yellow.
float3 throughLeaf(float3 color) {
    return color * float3(1.05, 1.15, 0.35);
}

/// `sun` is how much of the sun reaches it, and `around` all other light.
float3 lightOn(Tissue leaf, float3 normal, float3 to_eye, float sun, float3 around) {
    if (dot(normal, to_eye) < 0) normal = -normal;
    float facing = dot(normal, frame.sun_direction);

    float3 light = leaf.color * max(facing, 0) + leaf.through * max(-facing, 0);
    if (facing > 0) light += 3.14159 * facing * shine(normal, to_eye, frame.sun_direction, leaf.rough, float3(0.035));

    float3 mirrored = around * (0.03 + 0.12 * grazing(normal, to_eye)) * saturate(normal.y + 0.4);
    return light * sun * frame.sun_light + (leaf.color + leaf.through * 0.5) * around + mirrored;
}

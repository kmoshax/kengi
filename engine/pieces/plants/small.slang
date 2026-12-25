// Blades, and leaves from afar. They have only a few pixels, so what their corners tell is enough.
__exported import seen;

struct SmallPoint {
    float4 place : SV_Position;
    float3 normal : NORMAL;
    float3 color : COLOR;
    float open : OPEN;
    float sun : SUN;
    float2 moved : MOVED;
    nointerpolation float rough : ROUGH;
    nointerpolation uint nature : NATURE;
};

Seen seenSmall(SmallPoint input) {
    return { input.color, input.rough, normalize(input.normal), input.nature, 1, input.open, input.sun, input.moved };
}

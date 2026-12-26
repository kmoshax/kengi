// What was left on something solid. The game knows what it looks like.
import marks.layout;
import noise;
import own_marks;
import seen;

static Marks marks = *(Marks*)frame.pieces[marks_place];

struct MarkPoint {
    float4 place : SV_Position;
    float2 inside : INSIDE;
    nointerpolation float3 aside : ASIDE;
    nointerpolation float3 above : ABOVE;
    nointerpolation uint which : WHICH;
};

[shader("vertex")]
MarkPoint markVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    static const float2 corners[6] = {
        float2(-1, -1), float2(1, -1), float2(1, 1),
        float2(-1, -1), float2(1, 1), float2(-1, 1),
    };
    Mark mark = marks.left[which];
    float2 corner = corners[vertex];

    float3 level = normalize(cross(mark.away, abs(mark.away.y) > 0.9 ? float3(1, 0, 0) : float3(0, 1, 0)));
    float3 upright = cross(level, mark.away);
    float turn = hash(mark.at) * 6.283;

    MarkPoint output;
    output.aside = level * cos(turn) + upright * sin(turn);
    output.above = cross(output.aside, mark.away);
    // Far away, depth cannot tell it from the wall that it lies on.
    float in_front = 0.002 + 0.0006 * length(mark.at - frame.eye);
    float3 world = mark.at + mark.away * in_front + (output.aside * corner.x + output.above * corner.y) * mark.width * 0.5;
    output.place = mul(frame.view, float4(world, 1));
    output.inside = corner;
    output.which = which;
    return output;
}

[shader("fragment")]
Stain markPixel(MarkPoint input) {
    Mark mark = marks.left[input.which];
    MarkLook look = lookOfMark(mark.look, { input.inside, mark.color, hash(mark.at) * 90 });

    float3 normal = normalize(mark.away - input.aside * look.slope.x - input.above * look.slope.y);
    return stainOf(look.color, normal, look.open, look.covered);
}

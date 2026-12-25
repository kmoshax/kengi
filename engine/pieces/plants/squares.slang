// What grows where, and numbers that make every plant different and always the same.
__exported import heights;
__exported import plants.rays;

static Plants plants = readPlants();

/// What was chosen for this view.
static Chosen chosen = plants.chosen[view];

/// Three uneven numbers from 0 to 1 for three whole ones (Mark Jarzynski and Marc Olano, "Hash Functions for GPU Rendering", 2020).
float3 uneven(uint3 seed) {
    seed = seed * 1664525 + 1013904223;
    seed.x += seed.y * seed.z;
    seed.y += seed.z * seed.x;
    seed.z += seed.x * seed.y;
    seed ^= seed >> 16;
    seed.x += seed.y * seed.z;
    seed.y += seed.z * seed.x;
    seed.z += seed.x * seed.y;
    return float3(seed) * (1.0 / 4294967296.0);
}

/// What the game said about a square: the kind of tree or rock, its size, the sward and how thick that is. Nothing outside of the world.
uint4 squareAt(int2 at) {
    int2 in_world = at + int(plants.side / 2);
    if (any(in_world < 0) || any(in_world >= int(plants.side))) return 0;
    return plants.squares[in_world.y * plants.side + in_world.x] >> uint4(0, 8, 16, 24) & 255;
}

bool isTree(uint4 grows) {
    return grows.x > 0 && grows.x <= most_kinds;
}

/// The sward at a place, and how thick it is there, from 0 to 1.
struct Growing {
    uint sward;
    float thick;
};

/// Thickness goes evenly from the middle of one square to the next. Swards reach into each other: `chance` from 0 to 1 decides.
Growing growingAt(float2 place, float chance) {
    float2 in_squares = place / square - 0.5;
    int2 first = int2(floor(in_squares));
    float2 part = in_squares - first;

    Growing growing = { 0, 0 };
    float passed = 0;
    bool is_chosen = false;
    for (int i = 0; i < 4; i++) {
        int2 offset = int2(i & 1, i >> 1);
        float2 near = lerp(1 - part, part, offset);
        uint4 here = squareAt(first + offset);
        growing.thick += near.x * near.y * here.w / 255;
        passed += near.x * near.y;
        if (!is_chosen && here.w > 0 && chance <= passed) {
            growing.sward = here.z;
            is_chosen = true;
        }
    }
    return growing;
}

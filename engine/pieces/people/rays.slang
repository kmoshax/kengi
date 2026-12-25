// People, as rays see them: not at all. They throw shadows through the shadow map, and light passes through them.
__exported import hit;

void tracePeople(Ray ray, inout Hit hit) {}

/// Water closes around people.
bool isDryInPeople(float3 place) {
    return false;
}

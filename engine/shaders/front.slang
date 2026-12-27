// What somebody holds right before the eye is drawn in front of everything else, however near a wall is. On the screen it stays where it is.
// Only how far away it seems changes: all of it finds room between where a picture begins and `front_ends`.
__exported import frame;

/// Of all depths, which go from 1 near the eye to 0, those from here on belong to it.
static const float depth_of_front = picture_begins / front_ends;

/// `place` is on the screen, as `frame.view` gives it.
float4 broughtToFront(float4 place) {
    place.z = lerp(place.z, place.w, depth_of_front);
    return place;
}

/// How far away something really is that seems so far away in the picture.
float reallyFar(float seems) {
    if (seems > front_ends) return seems;
    return picture_begins * (1 - depth_of_front) / max(picture_begins / seems - depth_of_front, 1e-5);
}

/// Where a place in the world seems to be then. No wall takes the light from there.
float3 placeInFront(float3 world) {
    float far = dot(world - frame.eye, frame.forward);
    float seems = picture_begins / lerp(picture_begins / far, 1, depth_of_front);
    return frame.eye + (world - frame.eye) * (seems / far);
}

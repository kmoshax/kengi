// Plants, as rays see them.
__exported import hit;
__exported import plants.layout;

/// Only for a world that has plants.
Plants readPlants() {
    return *(Plants*)frame.pieces[plants_place];
}

void tracePlants(Ray ray, inout Hit hit) {
}

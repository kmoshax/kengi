// What is known about a material without looking at its pictures. Cheap enough for rays.
__exported import frame;

bool isScan(uint kind) {
    return kind >= first_scan;
}

Scan scanOf(Material material) {
    return frame.scans[material.kind - first_scan];
}

/// Whether it is a picture that says what is where, over scans that say everything small.
bool isPainted(Scan scan) {
    return scan.over != no_scan;
}

/// Whether there is nothing in some places.
bool hasHoles(Material material) {
    return isScan(material.kind) && (scanOf(material).fourth == covers || isLeaf(material));
}

/// Whether light comes through it, as through a leaf.
bool isLeaf(Material material) {
    return isScan(material.kind) && scanOf(material).fourth == covers_leaves;
}

/// What the colours in the pictures of a scan are multiplied with.
float3 dyeOf(Material material) {
    return material.tint * scanOf(material).dye;
}

/// Whether eyes and light go through it.
bool isClear(uint kind) {
    return kind == glass || kind == water;
}

/// How much of each colour of light it sends on, all of it together. It is what a ray needs.
float3 plainColor(Material material) {
    if (material.kind == lamp) return 0.8;
    return material.tint * (isScan(material.kind) ? scanOf(material).average : float3(0.85));
}

// Which lamps reach a place of the world. `layout.zig` says how the cells lie.
__exported import frame;

float lampCellSize(uint size) {
    return smallest_lamp_cell * (1 << size);
}

/// The first cell of a size. They go along with the eye.
int3 firstLampCell(uint size) {
    return int3(floor(frame.eye / lampCellSize(size))) - int3(lamp_cells_wide, lamp_cells_high, lamp_cells_wide) / 2;
}

/// Where its list is. `cell` is counted from the first one of its size.
uint lampListOf(uint size, int3 cell) {
    return ((size * lamp_cells_wide + cell.z) * lamp_cells_high + cell.y) * lamp_cells_wide + cell.x;
}

/// Where the list of lamps begins that reach a place, or 0 where there are none.
uint lampsNear(float3 position) {
    static const int3 most = int3(lamp_cells_wide, lamp_cells_high, lamp_cells_wide);
    for (uint size = 0; size < lamp_cell_sizes; size++) {
        int3 cell = int3(floor(position / lampCellSize(size))) - firstLampCell(size);
        if (all(cell >= 0) && all(cell < most)) return frame.lamp_lists[lampListOf(size, cell)];
    }
    return 0;
}

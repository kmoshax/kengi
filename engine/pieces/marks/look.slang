// What a game says about its marks. Each file in its folder `marks` has a function with the name of the file:
//
//   MarkLook hole(MarkPlace place)

struct MarkPlace {
    /// From -1 to 1, to the right and up along the mark.
    float2 inside;
    /// What the game gave this mark.
    float3 color;
    /// Another number for each mark, so that no two are alike.
    float seed;
};

/// It begins as nothing at all.
struct MarkLook {
    float3 color = 0;
    /// How much it hides of what it lies on.
    float covered = 0;
    /// How steep it goes up, to the right and up along the mark.
    float2 slope = 0;
    /// How much of the light from around comes there.
    float open = 1;
};

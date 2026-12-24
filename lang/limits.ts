// Limits of the engine that the compiler reports nicely. testing/run.ts checks that they match engine/.
export const MAX_PLAYERS = 64;
export const MAX_EVENT_BYTES = 64;
export const MAX_MESSAGE = 64 * 1024;
export const MAX_CELLS = 8 * 1024 * 1024;
export const MAX_KINDS = 64;
/** What blocks can be made of. The numbers must match those in shaders/map.slang. */
export const SURFACES: Readonly<Record<string, number>> = {
  plaster: 0,
  brick: 1,
  concrete: 2,
  planks: 3,
  metal: 4,
  gravel: 5,
  soil: 6,
  tiles: 11,
  sand: 12,
  rock: 13,
  grass: 14,
  bark: 15,
  leaves: 16,
  glass: 17,
  water: 18,
};

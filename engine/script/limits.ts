// What the compiler must know about the engine to report mistakes nicely. It is read from the engine itself.
import { constant, namesOf } from "../scene/authoring/layout.ts";

const memory = "bridge/bridge.zig";
export const MAX_PLAYERS = constant(memory, "max_players");
export const MAX_MESSAGE = constant(memory, "max_message");
export const MAX_CELLS = constant(memory, "max_cells");
export const MAX_KINDS = constant(memory, "max_kinds");
export const MAX_EVENT_BYTES = constant("runtime/world.zig", "event_bytes");

/** These need a picture that fits the shape, so blocks cannot be made of them. */
const FITTED = ["crate", "door", "barrel", "fence"];
/** What blocks can be made of. */
export const SURFACES: readonly string[] = [...namesOf("shaders/layout.zig", "Surface").keys()].filter(name => !FITTED.includes(name));

// What the compiler must know about the engine to report mistakes nicely. It is read from the engine itself.
import { constant, namesOf } from "../scene/authoring/layout.ts";

const memory = "bridge/bridge.zig";
export const MAX_PLAYERS = constant(memory, "max_players");
export const MAX_MESSAGE = constant(memory, "max_message");
export const MAX_CELLS = constant("bridge/ledger.zig", "most_bytes");
export const MAX_KINDS = constant(memory, "max_kinds");
export const MAX_EVENT_BYTES = constant("runtime/world.zig", "event_bytes");

/** Keys that a game can choose for its buttons. */
export const KEYS: readonly string[] = [...namesOf("input/input.zig", "Key").keys()].filter(name => name !== "none");
export const MAX_KEYS = constant("input/input.zig", "max_keys");
export const MAX_BUTTONS = constant("input/input.zig", "max_buttons");

/** These need a picture that fits the shape, so blocks cannot be made of them. */
const FITTED = ["crate", "door", "barrel", "fence"];
/** What blocks can be made of. */
export const SURFACES: readonly string[] = [...namesOf("shaders/layout.zig", "Surface").keys()].filter(name => !FITTED.includes(name));

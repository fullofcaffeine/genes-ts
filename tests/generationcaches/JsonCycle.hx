package tests.generationcaches;

import genes.ts.JsonValue;

/**
 * `JsonCycleOuter` and `JsonCycleInner` name each other; only
 * `JsonCycleInner` reaches a JSON helper directly.
 *
 * `GenerationCachesProbe` types this module after generation, so it is not
 * part of the test program and emits nothing. A search that starts at
 * `JsonCycleInner` sees its result type `JsonCycleOuter` first (a function
 * type is searched result first) and then finds `JsonValue` in the argument.
 * It ends there, before it reads `JsonCycleOuter`. A "no" for that typedef,
 * kept for the generation, would be the wrong answer for a later search of
 * `JsonCycleOuter`, which really reaches `JsonValue`.
 */
typedef JsonCycleOuter = {
  final inner: JsonCycleInner;
}

typedef JsonCycleInner = (value: JsonValue) -> JsonCycleOuter;

/**
 * Names `JsonPlain` before `JsonValue`. The search of this typedef sees both,
 * but only the second one is a helper: `JsonPlain` must not get a "yes".
 */
typedef JsonBeside = {
  final plain: JsonPlain;
  final value: JsonValue;
}

typedef JsonPlain = {
  final name: String;
}

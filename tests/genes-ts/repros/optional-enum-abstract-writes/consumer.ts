import { OptionalKindWrites } from "./out/typescript/OptionalKindWrites.js";
import type { Options } from "./out/typescript/OptionalKindWrites.js";

// A `@:ts.optional` field can be omitted or hold `undefined`.
const omitted: Options = {};
const explicitUndefined: Options = { kind: undefined, stage: undefined };
const present: Options = OptionalKindWrites.fromParameter("full");
const kind: "auto" | "full" | undefined = present.kind;
const stage: "shell" | "page" | undefined = OptionalKindWrites.fromPinnedParameter("page").stage;

// @ts-expect-error A `@:ts.optional` field does not accept null.
const wrongNull: Options = { kind: null };
// @ts-expect-error The field keeps its closed enum domain.
const wrongText: Options = { kind: "everything" };
// @ts-expect-error A generated function keeps its closed parameter domain.
OptionalKindWrites.fromParameter("everything");

// Control: an ordinary Haxe optional field still accepts Haxe's null.
const ordinaryNull: Options = { plain: null };

void [omitted, explicitUndefined, kind, stage, wrongNull, wrongText, ordinaryNull];

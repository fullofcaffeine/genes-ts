# A local with the name of an import binding

This fixture proves that a Haxe local never hides an import binding of its own
module, or a direct function or value of the same module. The problem was found
in a downstream application, but the fixture is plain Haxe and ESM: an extern
with two functions of a small ESM module, and two small modules with direct
bindings.

## The practical problem

A field-level `@:jsRequire` names one export of a JavaScript module:

```haxe
extern class Store {
  @:jsRequire("./store-module.js", "jar")
  static function jar(): Promise<Jar>;
}
```

Genes imports that export under its own name and emits `Store.jar()` as a call
of the import binding:

```ts
import {jar} from "./store-module.js"
```

Haxe sees `Store.jar()` as a static field read, so a local named `jar` is not a
conflict in Haxe:

```haxe
@:async
public static function read(): Promise<Null<String>> {
  final jar = await(Store.jar());
  return jar.get("session");
}
```

Before this change, Genes emitted that local with its Haxe name:

```ts
static async read(): globalThis.Promise<string | null> {
  const jar: Jar = await jar();
  //                     ~~~
  // TS2448: Block-scoped variable 'jar' used before its declaration.
  // TS2349: This expression is not callable.
  return jar.get("session");
}
```

A `let` or `const` local hides every outer binding of the same name in its
block, including the part before its own declaration. The call `jar()`
therefore reads the local, not the import. Classic JavaScript gives no
compile-time signal: the first call throws `ReferenceError: Cannot access
'jar' before initialization`. `await` and async functions are not required.
`final label = Store.label();` fails in the same way, and so does a closure
that calls `Store.label()` while an outer local `label` is in scope.

## What Genes emits now

The local gets the next suffix of Genes's ordinary local-name policy. The
import line, the export names, and every public declaration stay the same:

```ts
import {jar, label} from "./store-module.js"

static async read(): globalThis.Promise<string | null> {
  const jar_1: Jar = await jar();
  return jar_1.get("session");
}
```

Classic JavaScript gets the same names without types.

## The naming rule

`NamePlan` gives a local the next suffix when both facts hold:

1. the local's name is an import binding of the module, in the projection
   that the output profile prints; and
2. the function that declares the local, or a closure inside it, reads a
   runtime binding of that name. `LexicalBindingUsePlan` records each such
   read with its scope.

The rule checks the whole function, not only the local's block, because a
`var` and an unbraced classic `case` can extend a local beyond its block. It
renames the local, not the import, as Genes already does for a local with the
name of a same-module direct function (`reserveDirectBindings`). The import
keeps the export's name, so other modules and declarations do not change.

## Same-module direct bindings

A `@:genes.moduleFunction("direct")` function is emitted as the module
binding `direct`, and a `@:genes.moduleValue("greeting")` value as the module
binding `greeting`. `reserveDirectBindings` moves a local `direct` when its
own function calls `direct()`. It does not look into closures, so a local
that only a closure call can see kept its name:

```ts
static closureOnly(): string {
  const inner = function () {
    return direct();
    //     ~~~~~~ TS2349: This expression is not callable.
  };
  const direct: string = "outer:";
  return direct + inner();
}
```

Classic JavaScript threw `TypeError: direct is not a function`. For a direct
value, the closure returned the local's value, without an error.

The first fact of the naming rule therefore also accepts the module's own
direct binding names. The second fact is the same `LexicalBindingUsePlan`
query, which records a same-module direct read by its emitted name. The local
gets the same suffix (`direct_1`), and the suffix skips the same Haxe local
names.

The suffix of a local that must move skips every Haxe local name of the same
member, including the names in its closures and in the functions around it
(`AuthoredLocalNames` in `NamePlan.hx`). Without that, the rename could take a
name that another local already spells:

- classic output keeps `final label_1` as written, so a renamed `label` that
  also became `label_1` declared the name twice (`SyntaxError: Identifier
  'label_1' has already been declared`);
- a closure local `label_1` hid the outer renamed `label_1` that the closure
  reads, and a renamed closure local `label_1` hid an outer `label_1`. Both
  profiles then returned a wrong value without an error.

The same skip applies to a local renamed for a same-module direct function,
which had the same classic duplicate. TypeScript's ordinary suffixes for
repeated Haxe names (`value`, `value_1`) do not change.

Most modules have no local with the name of an import binding. For them the
first fact is one set lookup, and `LexicalBindingUsePlan` is not built. When
it is built, each emitter also asserts that it prints only runtime reads that
the plan recorded; a missed read stops the build instead of keeping a hiding
name.

## Cases

`src/importlocal/ImportCollision.hx`, `Direct.hx` and `DirectValue.hx`
contain one function for each case:

| Method | Case | Local name |
| --- | --- | --- |
| `read` | async local and its awaited import call | `jar_1` |
| `nested` | outer local, and a closure local that calls the import | `label_1` in each function |
| `closureOnly` | only a closure reads the import | `label_1` |
| `several` | two colliding locals in different blocks of one function | `label_1`, `label_2` |
| `unrelated` | negative control: the function reads no import | `label` |
| `innerLocalOnly` | negative control: the closure's local cannot see the outer read | `label` |
| `laterSuffix` | an authored `label_1` declared after the renamed local | `label_2`; `label_1` stays |
| `earlierSuffix` | an authored `label_1` declared before the renamed local | `label_2`; `label_1` stays |
| `closureSuffix` | a closure declares `label_1` and reads the outer renamed local | `label_2`; `label_1` stays |
| `enclosingSuffix` | a closure renames its local and reads the enclosing `label_1` | `label_2`; `label_1` stays |
| `Direct.directSuffix` | control: a local named like a same-module direct function, then an authored `direct_1` | `direct_2`; `direct_1` stays |
| `Direct.closureOnly` | only a closure calls the same-module function | `direct_1` |
| `Direct.closureLocal` | a closure declares `direct`, and a closure inside it calls the function | `direct_1` |
| `Direct.directAndClosure` | the function calls `direct()` itself and from a closure | `direct_1` |
| `Direct.noRead` | negative control: nothing calls `direct` | `direct` |
| `Direct.siblingLocal` | negative control: the closure's local cannot see the outer call | `direct` |
| `DirectValue.valueClosureOnly` | only a closure reads the same-module direct value | `greeting_1` |

## Validation

```sh
yarn test:import-local-collision
```

The test:

- compiles the fixture in the TypeScript and classic profiles;
- type-checks the TypeScript output with the pinned TypeScript 5, 6 and 7
  lanes and strict options;
- runs both outputs on Node and compares the transcript with a value reviewed
  by hand from `support/store-module.js` and the Haxe source;
- checks each local name in the table, the unaliased import line, and that no
  code line declares a local that calls the import of its own name;
- checks that each suffix case reads both the renamed local and the authored
  `label_1` or `direct_1`, and that each closure case returns the renamed
  local beside the closure's call; and
- reads both source maps: the renamed `jar_1` maps to its Haxe declaration.

Before the import rule, the first six cases failed in the first TypeScript
lane with 13 diagnostics (TS2448, TS2454, and TS2349), and the classic output
threw `ReferenceError: Cannot access 'label' before initialization`.

With the import rule but before the member-wide skip, the classic output
failed to load (`SyntaxError: Identifier 'label_1' has already been
declared`), the same-module control printed `const direct_1` twice, and the
TypeScript output returned `yy` and `LL` instead of `Ly` and `Lx` for the two
closure cases.

Before the same-module closure rule, the first TypeScript lane reported TS2349
twice (`closureOnly` and `closureLocal`), and the classic output threw
`TypeError: direct is not a function`.

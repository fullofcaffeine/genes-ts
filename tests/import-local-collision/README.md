# A local with the name of an import binding

This fixture proves that a Haxe local never hides an import binding of its own
module. The problem was found in a downstream application, but the fixture is
plain Haxe and ESM: an extern with two functions of a small ESM module.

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

Most modules have no local with the name of an import binding. For them the
first fact is one set lookup, and `LexicalBindingUsePlan` is not built. When
it is built, each emitter also asserts that it prints only runtime reads that
the plan recorded; a missed read stops the build instead of keeping a hiding
name.

## Cases

`src/importlocal/ImportCollision.hx` contains one method for each case:

| Method | Case | Local name |
| --- | --- | --- |
| `read` | async local and its awaited import call | `jar_1` |
| `nested` | outer local, and a closure local that calls the import | `label_1` in each function |
| `closureOnly` | only a closure reads the import | `label_1` |
| `several` | two colliding locals in different blocks of one function | `label_1`, `label_2` |
| `unrelated` | negative control: the function reads no import | `label` |
| `innerLocalOnly` | negative control: the closure's local cannot see the outer read | `label` |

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
  code line declares a local that calls the import of its own name; and
- reads both source maps: the renamed `jar_1` maps to its Haxe declaration.

Before the fix, the same test failed in the first TypeScript lane with 13
diagnostics (TS2448, TS2454, and TS2349), and the classic output threw
`ReferenceError: Cannot access 'label' before initialization`.

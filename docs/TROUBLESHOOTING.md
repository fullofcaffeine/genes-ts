# Troubleshooting (genes-ts)

This page covers the most common “first week” issues when using genes-ts.

## “It emitted `.ts`, but Node can’t run it”

genes-ts emits **TypeScript source** when `-D genes.ts` is enabled. You still need
to compile it with `tsc` (or a bundler) before running.

Recommended layout:
- `src-gen/**` — genes-ts output (TS source)
- `dist/**` — `tsc` output (JS runtime)

See `docs/typescript-target/COMPILER_CONTRACT.md`.

## “Cannot find module `./Foo.js`” (or runtime import errors)

By default, genes-ts emits explicit `.js` import specifiers in generated TS for
Node ESM compatibility.

Make sure your `tsconfig.json` uses NodeNext resolution, e.g.:
- `module: "NodeNext"`
- `moduleResolution: "NodeNext"`

If you are in a bundler-first project and want extensionless imports instead,
compile with:
- `-D genes.ts.no_extension`

See `docs/typescript-target/IMPORTS.md`.

## “My TS output has `T | null` everywhere” (nullability mismatch)

genes-ts supports two common profiles:

- **TS-strict (default)**: `strictNullChecks: true` → `Null<T>` becomes `T | null`
- **Haxe-null-tolerant**: `strictNullChecks: false`
  - recommended to pair with `-D genes.ts.no_null_union`

See `docs/typescript-target/TYPING_POLICY.md`.

## “`Type.resolveClass(...)` stopped working”

If you enabled:
- `-D genes.ts.minimal_runtime`

then genes-ts will not automatically register user-defined types into `$hxClasses`
and `$hxEnums`, which is what Haxe’s string-based reflection helpers depend on.

Fix:
- disable `genes.ts.minimal_runtime`, or
- avoid string-based reflection and use direct references.

See `docs/typescript-target/MINIMAL_RUNTIME.md`.

## “React output doesn’t typecheck / compiles with the wrong JSX runtime”

genes-ts can emit `.tsx` or low-level `.ts` React output depending on your output
file extension:
- `.tsx` output: `-js .../index.tsx`
- low-level `.ts` output (uses `React.createElement(...)`): `-js .../index.ts`

TypeScript config matters:
- default expectation is `jsx: "react-jsx"` (React 17+ automatic runtime)
- if you need classic runtime (`jsx: "react"`), compile with:
  - `-D genes.ts.jsx_classic`

Classic Genes JS lowers the same JSX markers to React-compatible runtime calls.
Inline markup remains an explicit parser opt-in outside TS mode:

- `-D genes.react.inline_markup`, or `@:jsx_inline_markup` on one class
- the runtime namespace defaults to `react`
- override it with `-D genes.react.jsx_runtime_module=<compatible-module>`

If you intentionally set `genes.react.jsx_runtime_module=none`, any profile
that needs `createElement` fails with `GTS-JSX-CAPABILITY-001` at the Haxe
markup source position. This is a capability diagnostic, not a missing-import
or runtime-marker bug.

See `docs/typescript-target/REACT_HXX.md`.

## “GTS-REACT-KEY-001: ... is an item of an array but has no key”

This is a warning by default, and an error with
`-D genes.react.list_keys=error`. An HXX element or fragment goes into an array (an array literal, `push`, an
array comprehension, or a `map` callback) without a `key`. React would print
"Each child in a list should have a unique key prop" at runtime and can mix up
the items' state when the list changes. Add a key that identifies the item:

```haxe
<ul>{todos.map(todo -> <li key={todo.id}>{todo.title}</li>)}</ul>
```

A `<>...</>` fragment cannot carry a key; use one keyed element or a keyed
fragment component instead. Set `-D genes.react.list_keys=error` to make a
missing key fail the build, or `-D genes.react.list_keys=off` for a JSX
runtime that has no keys. See
`docs/typescript-target/REACT_HXX.md`, section "List items need a key".

If an unkeyed list compiles without this diagnostic, and even an unknown
`-D genes.react.list_keys` value is accepted, the build does not install the
React audit of Genes' `extraParams.hxml`. Add
`--macro genes.react.ReactListKeysMacro.install()` to install the list-key
check alone.

## “TypeScript says `@ts-expect-error` is unused in snapshots”

This usually means the generated TS became “too loose” (e.g. an `any` leaked) and
TypeScript no longer produces the expected error.

This is intentional: unused `@ts-expect-error` directives are a regression signal.

See `docs/typescript-target/REACT_HXX.md` (“Typechecking behavior”).

## “Haxe DCE removed something my TS code imports”

Haxe dead-code elimination does not “see” imports from TS-authored modules.

If a symbol is only referenced from TS, it may be removed from generated output.

Fix:
- reference it from Haxe once, or
- mark it `@:keep`.

The todoapp interop harness demonstrates the pattern.

See `docs/typescript-target/IMPORTS.md` (“TS importing Haxe-generated modules”).

## “Debugging shows generated TS, not my `.hx`”

At runtime you execute JS produced by `tsc`, so the debugger typically uses:
- JS → TS source maps (from `tsc`)

genes-ts also emits Haxe → TS maps when using `-debug`, but composing maps into
JS → Haxe is not guaranteed in v1.

See `docs/typescript-target/DEBUGGING.md`.

## “`--times` shows a few seconds, but the build takes minutes” (macOS)

On macOS, the numbers that Haxe 4.3.7 prints for `--times` are not seconds.
Haxe reads the Mach clock, calculates the conversion to nanoseconds, and then
returns the raw clock value. On Apple Silicon one raw unit is 125/3
nanoseconds, so every row is 41.67 times too small. On a Mac whose raw unit
is one nanosecond, the rows are seconds.

Example from one Apple Silicon host: Haxe printed a total of 1.976, and the
client measured 82.4 s. 1.976 x 125 / 3 = 82.3 s. No time was missing.

What to do:

- Use the wall time of the Haxe client as the absolute time.
- Use the `--times` rows as shares of that wall time. All rows of one run use
  the same clock.
- Do not look for "untimed" work until you have multiplied the total.

`tests/compile-stage-report/README.md` describes the same defect for the stage
report, which records it as `known-unscaled-macos-monotonic-clock`.

The clocks of the incremental generation report (`<descriptor>.report.json`
of `-D genes.dev_incremental`: `generationMs`, the module and stage clocks)
are not affected: they read `Sys.time()` in the macro interpreter, which is
wall-clock seconds on every platform. Do not subtract them from unscaled
`--times` rows.

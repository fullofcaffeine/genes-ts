# genes-ts — compiler contract (Haxe 4.3.7)

This document locks the **user-facing contract** for **genes-ts**, a Haxe→TypeScript compiler built on the Genes-style JS platform pipeline.

This document specifically describes the **TypeScript source output mode** (enabled with `-D genes.ts`). The same library also supports **classic Genes JS output** when `-D genes.ts` is not set (see `readme.md`).

## Goals

- Emit **idiomatic TypeScript** (both code style and project/module structure).
- Be **semantically faithful** to Haxe→JS on Haxe 4.3.7.
- Type-check the declared supported profiles under a strict TS configuration,
  while keeping escape hatches narrow and auditable. A passing `tsc` build is
  one evidence layer, not a blanket public-surface soundness proof.
- Keep TypeScript-specific helper abstractions target-polymorphic: they may emit
  richer TS types in `-D genes.ts` mode, but must have a tested classic erasure,
  runtime lowering, or explicit target guard without lowering TypeScript output
  quality. The bounded same-source contract is exercised by
  `yarn test:dual-output`; passing it does not imply universal equivalence.
- Support two runtime profiles:
  - **Default:** Haxe runtime compatibility (reflection-friendly).
  - **Opt-in:** minimal runtime / “TS-first” mode (less Haxe runtime surface).
- Provide optional authoring sugar for modern JS/TS patterns (e.g. `@:async` + `await(...)`).

## Abstract class methods

A caller with an abstract base type can call its retained abstract methods.
For example, Haxe's `abstract public function identity<T>(value: T): T;`
becomes `abstract identity<T>(value: T): T;` on a TypeScript `abstract class`.
TypeScript checks the result type and rejects direct construction of the base.
Only the subclass supplies the JavaScript method at runtime.

`tests/TestAbstractClass.hx` exercises dispatch through the base type.
`yarn test:focus -- typescript-full` also checks the emitted declarations.
A strict TypeScript consumer must reject a numeric result assigned to a string,
direct construction of the base and a concrete subclass missing its methods.
A closed string enum abstract keeps its literal alternatives in the declared
argument and result even after Haxe removes the constants.

Changing a parent class to abstract can change how a subclass in a different
file extends it. The compiler server refuses a preview of the parent alone.
`yarn test:compiler-server:module --only=abstract-parent` checks that refusal
with source maps disabled and compares the next full build with a cold build.

## Local generic functions

Local Haxe functions retain their declared type parameters in TypeScript:

```haxe
function identity<T>(value:T):T return value;
final number:Int = identity(7);
final text:String = identity("seven");
```

Genes emits a generic callable type and a generic function expression. Haxe's
typed local declaration supplies the parameters and constraints. Nested
parameters with the same name receive distinct TypeScript names when an outer
scope must remain visible. Recursive functions retain their parameters across
Haxe's separate declaration and assignment. These changes affect type syntax;
classic JavaScript keeps the same runtime behavior.

The regression is `tests/TestLocalGenericFunctions.hx`. Run `yarn test` and
`yarn test:genes-ts:full` sequentially because both gates use classic artifacts
under `bin/`.

## Non-goals (for 1.0)

- Haxe 5 `--custom-target`. Haxe 4.3.7 first.
- Guaranteed Haxe→TS→JS sourcemap composition. (We will ship Haxe→TS maps early; composition is a later milestone.)
- Treating successful TypeScript compilation alone as proof that every exported
  interface, imported type, declaration, or npm package shape is precise.

Haxe 5 preview runs as a non-blocking early-warning job; it is not a support
claim and does not change the Haxe 4.3.7 user contract. TypeScript output and
compiler-API lanes are defined separately in `../TOOLCHAINS.md`.

## How users invoke the compiler (Haxe 4.3.7)

This target runs under the Haxe **JS platform** and is enabled via a define.

Note: the haxelib name is **genes-ts** (used via `-lib genes-ts`), but the Haxe package namespace remains `genes.*`.

Minimal invocation:

```hxml
-lib genes-ts
-cp src
--main my.app.Main

# IMPORTANT: still uses -js because we compile on the JS platform.
# By default this filename defines the output directory and “main module”.
-js src-gen/index.ts

# Enable TS emission
-D genes.ts
```

To emit TSX (so JSX markers print real TSX markup), use a `.tsx` output:

```hxml
-js src-gen/index.tsx
-D genes.ts
```

Host tooling that needs an isolated destination can keep this checked HXML and
select one request-local Genes owner:

```bash
haxe build.hxml -D genes.output=.generated/review/index.tsx
```

This is not a second Haxe target. Haxe still writes only to a private compiler
sentinel, while Genes transactionally publishes the selected implementation,
declarations, source maps, support files, and ownership manifest. The authored
`-js` destination remains untouched. Use one exact lowercase suffix: `.ts` or
`.tsx` with `genes.ts`; classic output accepts `.js`, `.jsx`, or `.mjs`.
Configure both `genes.output` and `genes.ts` before
`genes.Generator.use()`—late macro mutation fails before publication.

See [Compiler workflows](../WORKFLOWS.md#let-a-host-select-an-isolated-output-target)
for the complete host contract, failure behavior, and repeated-define caveat.

## Output layout

- Output directory is derived from the selected Genes destination: normally
  `-js <path>`, or `-D genes.output=<path>` for an isolated host request.
  - Example: `-js src-gen/index.ts` causes files to be written under `src-gen/`.
- Output is **file-per-module** (like Genes today), using ESM.
- Entry module is the selected output basename (e.g. `index`).
- One compilation is published transactionally. Implementations, declarations,
  source maps, and TS support files become visible only after every planned
  artifact has emitted successfully.
- Every non-empty implementation, declaration, or TS support source file ends
  with exactly one LF and no trailing blank line. This publication rule covers
  `.ts`, `.tsx`, `.js`, `.jsx`, `.mjs`, and `.d.ts`; it does not normalize source
  maps, manifests, or other non-source artifacts.
- A hidden `.genes-output-<readable-entry>-<digest>.manifest` records both the
  exact configured output basename (including `.ts`, `.tsx`, or `.js`) and the
  relative paths that entrypoint owns. The readable part is for people; the
  full digest prevents sanitized punctuation from becoming identity. A later
  successful build removes stale paths only from the matching v2 manifest and
  never removes unrelated assets or files owned by a different entrypoint or
  tool. Ambiguous v1 manifests are left untouched because their stem-only
  format cannot prove which modern owner created them.
- A failed build restores the prior generated bytes and ownership manifest,
  including classic JS builds where Haxe itself normally cleans the configured
  `-js` file after a generator error.

Dedicated generated-source directories remain the clearest convention. The
ownership manifest makes colocated user assets safe from Genes stale cleanup;
it cannot serialize an unrelated tool that writes the same path concurrently.

## Recommended directory conventions (TS output)

genes-ts only cares about the `-js <path>` you pass it, but we recommend a consistent
directory layout to avoid confusion when mixing TS compilation, bundling, and runtime artifacts:

- **`src-gen/`** (recommended default)
  - “Generated source” output from genes-ts (`.ts` / `.tsx`).
  - Consider this an intermediate source tree that is meant to be typechecked/bundled by TS tooling.
  - Typically gitignored.
- **`dist/`**
  - “Built artifacts” produced by TypeScript (and optionally bundlers): `.js`, `.d.ts`, `.map`, assets, etc.
  - Typically gitignored (unless you publish built artifacts).
- **`dist-ts/`** (optional, best used for examples / porting / audit trails)
  - A *checked-in* copy of the generated TS output (usually `dist-ts/src-gen/**`).
  - This is helpful when you want the repo to contain a stable, browsable “what genes-ts emits” tree
    (e.g. to demonstrate the app structure, or to make later TS-only porting easier).
  - This is **not** a good default output directory for day-to-day builds because “dist” implies runtime artifacts.

Example patterns:

1) Normal build (recommended):

```hxml
-js src-gen/index.tsx   # genes-ts output
```

Then TS/bundler produces:
- `dist/**` (runtime)

2) “Canonical generated TS tree” (opt-in):

```hxml
-js dist-ts/src-gen/index.tsx
```

Then TS/bundler still produces:
- `dist/**` (runtime)

## Packaging strategy (do both)

We support two consumption modes:

1) **TS source output (primary artifact)**
   - The compiler emits TS to `src-gen/` (or equivalent).
   - This is the readable “source of truth” for diffs, debugging, and review.

2) **Compiled npm distribution (recommended for publishing)**
   - A standard build step compiles `src-gen/` into `dist/`:
     - `dist/**/*.js` for runtime
     - `dist/**/*.d.ts` for types
     - optional `dist/**/*.map`

Recommended TypeScript build settings for packaging:
- `declaration: true`
- `outDir: dist`
- `rootDir: src-gen`

## Module resolution + import specifier policy (do both)

### Default: explicit `.js` import specifiers (recommended)

Generated TS imports will use `.js` specifiers, e.g.:

```ts
import { Foo } from "./foo/Foo.js";
```

This is intended to work well with:
- `moduleResolution: "NodeNext"`
- ESM runtime in Node after compilation (Node requires extensions)

### Opt-in: extensionless imports (bundler-first)

Users can opt into extensionless imports, e.g.:

```ts
import { Foo } from "./foo/Foo";
```

This is intended for bundler workflows and TS `moduleResolution: "Bundler"`.

## TS strictness

- **Supported/recommended profile:** `strict: true`; repository fixtures use
  strict TypeScript configurations.
- A Haxe optional parameter remains omittable when only a rest parameter
  follows it. Genes emits the nullable default needed for the function body to
  observe Haxe `null`; the rest parameter does not increase minimum arity.
- The consuming project owns `tsconfig.json`. Compiling under looser settings
  does not change the compiler's type-emission contract, while a passing strict
  build still proves only the public/consumer cases the project exercises.

## `Dynamic` mapping

- **Default:** `Dynamic -> any` (pragmatic, closest to Haxe intent, avoids huge friction).
- **Opt-in:** `Dynamic -> unknown` (forces narrowing/casts):
  - `-D genes.ts.dynamic_unknown`

## Enum abstracts

When the valid values are known, `enum abstract` types are emitted as **TS
literal unions** to avoid “stringly” APIs.

Example:
- `js.html.RequestCache` → `"default" | "no-store" | ..."`

A local declared with an enum-abstract type retains its closed literal union.
Nullable locals also keep `null`. For example,
`final code:Null<ReviewState> = parseReview(raw)` retains
`"pending" | "approved" | null`. A null check then permits a typed record
return without a TypeScript assertion. Genes captures the declared source type
before JavaScript lowering and recaptures it from cached compiler-server trees.
This works even when lowering has split an initializer into branch assignments.
Reassignment does not widen a declared enum domain: Haxe checks every assigned
value against that same type. A local declared as `String` remains broad.
The `tests/genes-ts/repros/exact-enum-abstract-projections` fixture proves known,
unknown, and null inputs in TypeScript and classic JavaScript.

When Haxe removes an enum match, the existing constructor-specific payload
projection also retains the receiver local's captured generic arguments.
Reading a payload with a closed enum-abstract type therefore agrees with its
destination local without a second assertion or a runtime conversion.

Ordinary enum constructor declarations also retain enum-abstract payload
domains. The constructor parameter and discriminated-union field use the same
captured source signature, so a switch can read the value directly. TypeScript
callers cannot supply text outside the declared domain. Classic JavaScript and
its existing declaration-profile policy are unchanged.

Closed enum-abstract leaves remain literal unions when nested under functions,
arrays, nullability, aliases, anonymous structures, and generic applications.
Haxe first validates that callers use the declared enum-abstract domain rather
than an unrelated string type. TypeScript output preserves that source contract
without `as`, a runtime wrapper, or a widened `string` intermediary. Generic
type declarations retain their own parameters;
one concrete use must never specialize a shared declaration.

A present enum-abstract value written into a `@:ts.optional` field keeps the
field's TypeScript contract, `T | undefined`. Haxe types the optional field as
`Null<T>`, but the write does not use that `null` arm: `{kind: kind}` emits
`{"kind": kind}`, not `(kind as "auto" | "full" | null)`. When TypeScript
sees a broader value, the assertion is to `"auto" | "full"`. This applies to
object-literal fields and to `=` assignments. A nullable value in an object
literal is still written as `(kind ?? undefined)`, and an ordinary Haxe
optional field keeps `T | null`. The
`tests/genes-ts/repros/optional-enum-abstract-writes` fixture proves these
writes under `strict` and `exactOptionalPropertyTypes`, and runs both output
profiles.

## Runtime profiles

### Default profile: Haxe runtime compatibility

Goal: preserve compatibility with Haxe JS runtime expectations and reflection-ish APIs.

Examples of things this mode may emit:
- class/enum registries (e.g. `$hxClasses`, `$hxEnums`)
- `__name__` and other identity helpers
- Genes `Register` helper usage where required for semantics (cycles, binds, etc.)

### Opt-in profile: minimal runtime / no reflection

Goal: allow users who don’t need portability/reflection to get output closer to “handwritten TS”.

In this mode we will *avoid* (where practical):
- global registries / reflection helpers
- extra identity fields that only exist for Haxe reflection

Current behavior (implemented):
- The compiler does **not** populate `$hxClasses` / `$hxEnums` registries.
  - This means `Type.resolveClass("...")` / `Type.resolveEnum("...")` return `null`.
  - Other Haxe runtime metadata is still emitted for now to preserve core stdlib behavior.

Tradeoff: some Haxe reflection APIs may not work or may become partial.

## Defines

Enable the target:
- `-D genes.ts` — emit TypeScript instead of JS
- `-D genes.output=<path>` — let a host select one request-local transactional
  destination without adding a second `-js` target. Use `.ts`/`.tsx` with
  `genes.ts`, or `.js`/`.jsx`/`.mjs` in classic mode; suffixes are lowercase
  and case-sensitive.
- `-D genes.output_descriptor=<file>` — the same selection, read from a file.
  The file has two or three base64 lines: `genes.output-descriptor-v1`, the
  base64 UTF-8 output path to write, and optionally the base64 UTF-8 published
  output path (same filename and extension, non-empty stem) used to compute
  relative source-map paths when a host stages candidates in a private folder
  and publishes their bytes unchanged. When line 3 is present, optional
  directive lines may also name `private-root <base64>` (an ephemeral
  candidate staging root whose unmapped files emit portable
  `haxe://classpath/...` identities) and
  `source-alias <base64 staged> <base64 published>` pairs for prepared
  companions published with the generation. A compiler-server host writes a
  new path into the same file for each request, so the define value stays the
  same and Haxe 4.3.7 keeps one server cache (it selects the cache by all
  define values). Do not set it together with `genes.output`; that, or a file
  that cannot be read, fails with `GENES-OUTPUT-TARGET-005`.

Import mode:
- `-D genes.ts.no_extension` — emit extensionless import specifiers (bundler-first). Default is `.js` specifiers.
- `-D genes.ts.no_null_union` — erase `Null<T>` unions (recommended with `strictNullChecks: false`).

Type strictness knobs:
- `-D genes.ts.dynamic_unknown` — map `Dynamic` to `unknown` instead of `any`.

Runtime profile:
- `-D genes.ts.minimal_runtime` — opt into minimal runtime / no-reflection output.
  - See `docs/typescript-target/MINIMAL_RUNTIME.md` for the current contract.
- `-D genes.library` — retain classes marked `@:genes.library` as reusable ESM
  roots, including their public signature-reachable graph. This works in TS
  mode; classic JS additionally requires `-D dts` so runtime and declarations
  cannot drift. Otherwise-unreferenced API packages must be typed explicitly,
  for example with `--macro include('my.library')`.

JSX/TSX:
- `-D genes.ts.jsx_classic` — when emitting `.tsx`, also emit `import * as React from "react"` so the output compiles under TypeScript `jsx: "react"` (classic runtime). Default expects `jsx: "react-jsx"`.
- `-D genes.react.jsx_runtime_module=<module>` — select the React-compatible
  namespace used by `.ts`, dynamic TSX tags, and classic JS JSX lowering
  (default `react`). `none` makes those capabilities fail before output.
- `-D genes.react.list_keys=warning|error|off` — what happens when an HXX
  element or `<>...</>` fragment that Haxe stores in an `Array` has no `key`
  (`GTS-REACT-KEY-001`). `warning` (the default) reports every such item and
  continues; `error` fails the build at the first one; `off` skips the
  check. Any other value fails with
  `GTS-REACT-KEY-002`. The React audit of `extraParams.hxml` runs this check.
  A build that leaves that audit out installs the check alone with
  `--macro genes.react.ReactListKeysMacro.install()`; without either, the
  define is not read. See `docs/typescript-target/REACT_HXX.md`, section
  "List items need a key".

- `-D genes.react_refresh_modules` — split each React module that has a
  `@:genes.reactComponent` function and another runtime declaration into
  `X.tsx` (the components, and `export type` of each exported typedef,
  class, interface and enum)
  and `X.fields.tsx` (everything else). `X.tsx` has no other runtime export,
  so React Fast Refresh (for example Vite with `@vitejs/plugin-react`) can
  hot-update an edit of a component and an edit of a non-component
  declaration, and keep React state. Generated importers take components from
  `X` and every other value from `X.fields`, after an import of `X`;
  `Genes.dynamicImport` loads both files. Hand-written code that imports a
  non-component value from `X` must do the same. TypeScript profile only;
  classic output fails with `GENES-REACT-REFRESH-001`. See
  `genes.ReactRefreshModulePlan` and `tests/react-refresh-modules/README.md`
  for the rules and limits.

Async/await sugar:
- `@:async` + `await(...)` are available via `genes.js.Async` (see `ASYNC_AWAIT.md`).

## Metadata

TS-specific overrides:
- `@:ts.type("...")` — override a type in emitted TS types (fields/typedefs/type params/etc.).
- `@:ts.returnType("...")` — override a function return type in emitted TS.
- `@:ts.instanceType` — on a non-generic `@:jsRequire` extern constructor,
  project instance type positions as `InstanceType<typeof ImportedValue>` while
  leaving value imports and both runtime profiles unchanged. This is the
  explicit contract for CommonJS `export =` const-plus-namespace constructors
  and package constructors whose `@:native` name overlaps `String` or
  `RegExp`; see `IMPORTS.md`.
- `@:ts.explicitTypeArguments` — on a generic callable, emit the exact
  method type arguments already selected by Haxe at each direct call. Use this
  only when TypeScript cannot reconstruct the same instantiation from the
  runtime arguments, such as a destination-constrained `null` or no-argument
  call. The metadata takes no arguments, rejects unresolved/broad types, does
  not follow runtime function-value aliases that have lost field identity, and
  erases completely in classic JavaScript. See
  [INTEROP.md](INTEROP.md#preserve-a-contextual-generic-extern-call).
- `genes.ts.TypeArguments.call(genericCall, witness...)` — compile-time-only
  preservation for a declaration-opted-in direct call whose exact Haxe
  type was erased before generic emission. Witnesses supply closed type facts,
  are never evaluated, must match generic declaration arity, and cause the TS
  local to infer from the specialized call instead of printing a wider erased
  annotation. The helper is absent from classic JavaScript. See
  [INTEROP.md](INTEROP.md#preserve-a-contextual-generic-extern-call).

Compatibility aliases (optional):
- `@:genes.type` and `@:genes.returnType` are supported as aliases for the TS metadata above.

## Recommended `tsconfig` baselines

See the example configs in `examples/typescript-target/`.

## Closed enum domains in React state

A React state value initialized from an optional enum-abstract prop keeps the
same closed domain in generated TypeScript. For example,
`State<View> = useState(props.initial ?? View.Canvas)` emits a state type such
as `"canvas" | "document"`, even when dead-code elimination removes the enum's
implementation fields. A local copied from an admitted projected state read
keeps that domain when the compiler proves it is never reassigned. A mutable
string local remains a string if later writes require that wider contract.
Only retained source witnesses use the saved domain. Ordinary late-stage type
lookups still match the ordinary printer, including loop locals lowered to
strings and their existing checked enum conversions.

The signature cache supplies the pre-elimination domain. The existing React
state initialization and projection plans supply the exact declaration and
read identities. The validated HXX plan preserves the same domain in generic
component calls emitted through React.createElement. This changes type annotations, not React initialization,
replacement, or evaluation order. Classic output keeps the same runtime calls.
The `tests/react-hooks` fixture checks strict TS/TSX, wrong-domain rejection,
classic React rendering and replacement, and deterministic regeneration.

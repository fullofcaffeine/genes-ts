# genes-ts

**genes-ts** is a general-purpose **Haxe → TypeScript / JavaScript** compiler
that runs on the Haxe **JS platform**. It emits either split ESM TypeScript
source (`.ts` / `.tsx`) or classic Genes ESM JavaScript from the same library.

This repo started as a fork of **Genes** (benmerckx/genes). It intentionally supports **two output modes** (selected by a define) so you can pick the best workflow per project.

The blocking toolchain pins **Haxe 4.3.7**. Generated output is checked against
TypeScript 5.5, 6, and 7; compiler-API tools use the TS6 compatibility bridge,
and Haxe 5 preview is a visible non-blocking signal. The exact machine-readable
contract lives in `config/toolchains.json` and is explained in
`docs/TOOLCHAINS.md`.

The compiler is production-capable for controlled, tested project profiles.
Its classic JavaScript runtime path is the more mature surface; TypeScript
implementation output, classic declarations, npm package shapes, and
same-source dual-output behavior have explicit compatibility gates and a
remaining roadmap. See `docs/ARCHITECTURE_ROADMAP.md` for the precise readiness
boundary and planned shared architecture.

## One Haxe authoring model, two first-class outputs

Inside the maintained dual-output boundary, an application can keep one typed
Haxe source model and shared Genes authoring APIs while selecting the output
that fits its host:

```text
typed Haxe source
  -> strict, readable TypeScript or TSX     (-D genes.ts)
  -> direct classic ESM JavaScript or JSX   (omit -D genes.ts)
```

TypeScript output is a product surface, not an intermediate syntax dump. It
should remain readable and fit the checked host workflows. Repository evidence
covers idiomatic ESM, strict TypeScript typing, downstream declaration
generation, Haxe-to-TypeScript source maps, React, and an esbuild-based
application path. It does not imply compatibility with arbitrary linters,
editors, bundlers, package shapes, or composed source maps. For the checked
dual-output corpora, classic output preserves the exercised Haxe runtime
behavior without requiring a TypeScript compilation step. Features advertised
as dual-output require owned evidence in both profiles; profile-specific
capabilities may lower explicitly or fail with a documented diagnostic.

Direct JavaScript is not inherently faster at runtime. TypeScript annotations
do not execute after downstream compilation, so removing that compilation step
is not itself a runtime-speed optimization. Genes uses distinct TypeScript and
classic emitters, so measure runtime performance separately. The direct profile
is useful when a shorter build path, fewer toolchain requirements, or a
deployable JavaScript artifact matters.

This is also different from converting arbitrary TypeScript directly to
JavaScript. TypeScript already provides that compilation step. The experimental
`ts2hx` workflow can migrate its strict, proven subset into Haxe. With
`--runtime-profile genes-esm`, supported generated trees target both maintained
Genes output profiles; assisted output carries no execution or parity claim.
The exact supported dual-output boundary remains the checked corpus described
in [`docs/OUTPUT_MODES.md`](docs/OUTPUT_MODES.md), not a blanket compatibility
claim.

## Documentation

- [`AGENTS.md`](AGENTS.md) — newcomer and agent quick start, source navigation,
  workflow boundaries, and verification map
- `docs/README.md` — documentation index (start here)
- `docs/WORKFLOWS.md` — choose an end-to-end Haxe/TS/JS or ts2hx workflow
- `docs/ARCHITECTURE.md` — compiler pipeline, ownership boundaries, and contributor fixture guide
- `docs/typescript-target/COMPILER_CONTRACT.md` — TS target contract
- `docs/typescript-target/TYPING_POLICY.md` — TS typing rules + profiles
- `docs/typescript-target/INTEROP.md` — Haxe ↔ TypeScript interop cookbook
- `docs/typescript-target/IMPORTS.md` — handwritten and dts2hx-generated npm interop
- `docs/TROUBLESHOOTING.md` — common failure modes + fixes
- `docs/OUTPUT_MODES.md` — TS output vs classic Genes JS output
- `docs/NULL_SAFETY.md` — package-scoped Haxe null safety, TypeScript
  `strictNullChecks`, and JavaScript `null`/`undefined` boundaries
- `docs/MODULE_FUNCTIONS.md` — analyzer-visible module functions without a delegating wrapper
- `docs/MODULE_VALUES.md` — closed module-level values as direct ESM constants
- `docs/CSS_MODULES.md` — processor-authoritative closed CSS Module types,
  exact TypeScript import declarations, and both runtime output modes
- `docs/ARCHITECTURE_ROADMAP.md` — readiness boundary and shared TS/JS architecture roadmap
- `docs/TOOLCHAINS.md` — blocking and preview Haxe/Node/TypeScript lanes
- `docs/ts2hx/USAGE.md` — ts2hx workflows (TS/JS → Haxe) + roundtrip harness
- `CONTRIBUTING.md` — contribution guidelines

## Feature highlights

- **Two output modes** in one library:
  - Haxe → **TypeScript source** (`-D genes.ts`)
  - Haxe → **ESM JavaScript + optional `.d.ts`** (classic Genes mode)
- **Strict TS builds** for the supported fixtures, with closed generated interfaces and negative consumer checks
- **Target-polymorphic helper types** such as `genes.ts.Undefinable<T>` and `genes.ts.Unknown`: rich TypeScript in TS mode and paired runtime behavior in classic JS for the exercised helpers
- **React authoring** from Haxe:
  - TSX output (`.tsx`) or low-level `React.createElement(...)` output (`.ts`)
  - inline markup (`return <div>...</div>;`), default-on in TypeScript mode
  - equivalent React-compatible `createElement(...)` lowering in classic JS
- **JS/TS interop helpers** via `genes.ts.Imports` (consume existing TS/TSX easily)
- **Closed CSS Module types** from a host processor's exact manifest, with
  Haxe completion, early missing-class errors, and one ordinary runtime import
- **Generic ESM directive prologues** via literal-only
  `@:genes.moduleDirective(...)`, shared by TypeScript and classic output
- **Analyzer-visible module functions** via validated
  `@:genes.moduleFunction("exactName")`, preserving the Haxe static-method API,
  runtime property descriptor, initialization order, and declarations without
  a delegating wrapper; pair it with matching `@:expose("exactName")` to publish
  that same function through stable owner-module and compilation-root ESM
  bindings in both TypeScript and JavaScript profiles
- **Closed direct module values** via `@:genes.moduleValue("exactName")`, which
  emits literal Haxe data as a typed ESM `const` and rejects unsafe eager
  computations before JavaScript can fail during module loading
- **npm declaration ingestion** via a pinned, deterministic dts2hx bridge whose
  externs are exercised through both TS and classic JS output
- **Async/await sugar** (`@:async` + `await(...)`) emitting native `async`/`await`
  in both Genes profiles, plus stock-Haxe support for syntax-lowered anonymous
  async functions and a clear guard for named methods
- **Layered harness**: snapshots, strict `tsc`, negative type consumers, runtime smoke, classic JS assertions, exact source-map/determinism/output-budget evidence, and todoapp E2E (Playwright)
- **ts2hx experiment**: fail-closed TS/JS → Haxe subset migration plus explicitly lossy assisted scaffolding
- **Secret scanning** in required CI plus an installable staged pre-commit
  guard (`gitleaks`)
- **Staged Haxe formatting** through the repository's existing
  `hxformat.json`, without sweeping partially staged edits into a commit
- **Dependency vulnerability scanning** in CI + local (`osv-scanner`)

## Install

With lix:

```bash
lix +lib genes-ts
```

## Basic usage (Haxe → TS)

```hxml
-lib genes-ts
-cp src
--main my.app.Main

# Still uses -js because we compile on the JS platform.
-js src-gen/index.ts

# Enable TS emission
-D genes.ts
```

Then compile TypeScript to JS (Node ESM example):

```bash
tsc -p tsconfig.json
node --enable-source-maps dist/index.js
```

See:
- `docs/typescript-target/COMPILER_CONTRACT.md`
- `examples/typescript-target/`

## Output modes

### 1) TypeScript source output (genes-ts mode)

Enable with `-D genes.ts`.

- Output: `src-gen/**/*.ts` (or `.tsx` if your `-js` output ends with `.tsx`)
- Requires a TS build step (`tsc` / bundler) to produce runnable JS
- Best for:
  - migrating a Haxe codebase to “pure TS”
  - deep TS ecosystem interop (React, modern ESM tooling, etc.)
  - reviewing/debugging generated output as readable TS

### 2) Classic Genes JS output (ESM + optional `.d.ts`)

Default when `-D genes.ts` is **not** set.

```hxml
-lib genes-ts
-cp src
--main my.app.Main

-js dist/index.js
-D dts
```

- Output: `dist/**/*.js` (plus `dist/**/*.d.ts` when `-D dts` is set)
- No TS compiler required (useful when TS compilation is a net negative)
- Best for:
  - Haxe-first projects that want modern split ESM output
  - keeping the runtime pipeline small and fast

Classic `.d.ts` generation now preserves `Null<T>` precisely and has a strict
external-consumer plus semantic exported-type gate. Treat declarations as a
bounded surface: the checked fixtures cover inferred/imported weakness as well
as literal unsafe types, but do not certify arbitrary raw metadata or packages.

For reusable packages, `-D genes.library` plus `@:genes.library` opts selected
classes into matched public retention. Classic output requires `-D dts`; the
same source can also emit TypeScript with `-D genes.ts`. Without the library
define, the marker is inert and ordinary application DCE remains compact. See
`docs/OUTPUT_MODES.md#reusable-library-profile`.

For tools that inspect ECMAScript directive prologues, place one or more
literal markers on a single top-level declaration in the Haxe module:

```haxe
@:genes.moduleDirective("custom-mode")
@:genes.moduleDirective("strict-boundary")
class Boundary {}
```

Both implementation profiles emit semicolon-terminated string statements in
source order before banners and imports. Explicit termination prevents a
following expression-continuation token from attaching through ASI. Exact
repeats are coalesced. The marker never creates a DCE root, and classic `.d.ts`
files omit runtime directives. See
`docs/OUTPUT_MODES.md#module-directive-prologues`.

## Target-polymorphic helpers

Some JavaScript and TypeScript APIs distinguish shapes that plain Haxe does not model directly. For example, TypeScript often uses `T | undefined`, while Haxe normally reaches for `Null<T>`.

The recommended authoring style for JS/TS ecosystem projects is **TS-minded Haxe**: write clear Haxe first, but model real TypeScript/JavaScript boundary contracts precisely when they matter. Use Haxe typedefs, enums, abstracts, externs, and small `genes.ts` helpers instead of broad `Dynamic` or raw emitted TypeScript strings.

Examples of these helpers:

- `genes.ts.Undefinable<T>` for APIs where absence is JavaScript `undefined`, not `null`.
- `genes.ts.Unknown` for untrusted runtime values that should be decoded or narrowed before application code uses them.
- `genes.ts.UnknownNarrow`, `UnknownRecord`, and `UnknownArray` for guarded reads from untrusted JavaScript values.
- `genes.ts.Imports` for typed imports from existing JS/TS/TSX modules without hand-writing fragile import strings at every call site.
- `genes.js.ArrayCallbacks` as a Haxe static extension for native JavaScript
  Array operations such as `findIndex` that Haxe 4.3 does not expose.
- `genes.TemplateLiteral` when a string's template shape is part of its TypeScript type.
- `genes.LeadingComment` to print a block comment, such as a gettext `translators:`
  comment, directly before one expression in both output profiles
  ([Leading comments](docs/typescript-target/INTEROP.md#leading-comments)).
- `@:ts.instanceType` for CommonJS `export =` constructor values whose `@types`
  declaration exposes the instance through a merged namespace, and for package
  constructors whose native `String` or `RegExp` name would otherwise be
  mistaken for a JavaScript built-in in public types.
- `@:ts.explicitTypeArguments` for the uncommon generic extern where Haxe uses
  a destination type that TypeScript cannot recover from `null`, an empty
  argument list, or another weak call-site value. It emits the precise
  Haxe-selected `<...>` arguments in TS and erases in classic JS; ordinary
  extern calls keep native TypeScript inference. When Haxe erases a
  primitive-backed abstract before the call reaches the emitter, a typed
  library macro may use `genes.ts.TypeArguments.call(externCall, witness...)`
  to preserve that pre-erasure type on the same direct call with no runtime
  helper or target assertion.

They are useful when the JavaScript/TypeScript ecosystem has a real contract that Haxe does not express directly. The helper gives that contract a Haxe name, keeps the unsafety or TS-specific syntax in one maintained place, and lets the compiler choose the right output for each target.

genes-ts handles this with small Haxe helper abstractions instead of asking you to write raw TypeScript strings everywhere.

For example, import `ArrayCallbacks` with `using` so the native operation reads
like the familiar JavaScript Array method:

```haxe
using genes.js.ArrayCallbacks;

final index = ["draft", "ready"].findIndex(value -> value == "ready");
```

The helper is inline. TypeScript output contains the native operation directly:

```ts
const index: number = ["draft", "ready"].findIndex(function (value: string): boolean {
  return value == "ready";
});
```

Classic Genes JavaScript emits the same operation with the type annotations
removed:

```js
const index = ["draft", "ready"].findIndex(function (value) {
  return value == "ready";
});
```

The result follows JavaScript: it is the first matching index, or `-1`.
This initial helper gives the Haxe callback only the value. The broader
JavaScript callback also receives the index and source array; a later API can
expose those arguments without weakening this simple contract.

The longer `ArrayCallbacks.findIndex(values, callback)` form is still valid,
but the extension form is the normal application API.

`Undefinable<T>` means “a `T`, or JavaScript `undefined`.” It exists because many JS/TS APIs use `undefined` to mean “not provided,” while Haxe `Null<T>` naturally maps to `null`. Keeping that distinction matters for strict TypeScript APIs, optional object fields, DOM/Node/npm externs, and config/env maps where `null` and `undefined` are different contracts.

```haxe
import genes.ts.Undefinable;

typedef ProcessEnv = haxe.DynamicAccess<Undefinable<String>>;

final missing = Undefinable.absent();
```

In TypeScript output, `Undefinable<String>` can print as `string | undefined`. In classic Genes JS output, the type annotation disappears but `Undefinable.absent()` still emits the runtime JavaScript value `undefined`.

`TemplateLiteral.value` preserves the shape of an authored Haxe interpolation
when TypeScript uses a template-literal type. For example:

```haxe
import genes.TemplateLiteral;

@:ts.type("`/records/$${string}`")
abstract RecordHref(String) from String to String {}

function href(id:String):RecordHref {
  return TemplateLiteral.value('/records/${StringTools.urlEncode(id)}');
}
```

genes-ts emits the return value as
`` `/records/${encodeURIComponent(id)}` ``. The ordinary Haxe expression
`'/records/${StringTools.urlEncode(id)}'` emits string concatenation instead;
TypeScript widens that result to `string` and rejects it as `RecordHref`.
Classic Genes emits the helper call as equivalent ordered concatenation. Every
interpolation must already be a `String`, each is evaluated once, and an
arbitrary runtime `String` is rejected because it is not authored template
syntax. The compiler marker and helper import never appear in either output.

`Unknown` means “this value crossed a runtime boundary and has not been
validated yet.” It intentionally does not let application code use the value
directly. Use `UnknownNarrow` for the first guarded step, then copy validated
data into normal Haxe records, arrays, maps, enums, or abstracts:

```haxe
import genes.ts.Unknown;
import genes.ts.UnknownNarrow;

function decodeName(raw:Unknown):Null<String> {
  final record = UnknownNarrow.record(raw);
  if (record == null)
    return null;

  return UnknownNarrow.string(record.get("name"));
}
```

In TypeScript output, `UnknownRecord` is a read-only
`Readonly<Record<string, unknown>>` view and `UnknownArray` is a
`readonly unknown[]` view. In classic Genes JS output, those type annotations
erase while the same runtime checks (`typeof`, `Array.isArray`,
`Object.keys`, and own-property reads) remain executable ES6. This is useful
for `JSON.parse`, `fetch().json()`, plugin payloads, host callbacks, caught JS
values, and other places where the runtime value is real but not yet trusted.

This is useful because one Haxe source is designed to target both workflows:

- **TypeScript mode** keeps a precise, idiomatic TS surface for the exercised contracts.
- **Classic JS mode** erases TS-only annotations while preserving the paired helpers' tested ES6 runtime behavior.

That means you can write Haxe with TypeScript in mind, compile to rich
TypeScript for review and ecosystem interop, or compile to plain ES6 when
performance, build simplicity, or runtime constraints make that preferable.
The authoritative `yarn test:dual-output` corpus now proves the checked runtime,
declaration, resource, DCE, import, reflection, and source-map-shape contracts
across TS, classic, standard Haxe JS, and a vanilla-compatible core. General
equivalence outside that corpus remains experimental. JSX has its own
same-source TSX/JSX/classic runtime differential under the React gate; it does not
turn either bounded corpus into a universal language-parity claim.

ES6 support is not a lowest-common-denominator mode. TypeScript output should stay precise and readable; portability is implemented through maintainable compiler architecture and target-specific emitters.

## React TSX authoring

genes-ts includes a compile-time JSX-ish macro that lowers to React nodes:

```haxe
import genes.react.JSX.*;

return jsx('<div className="x">{title}</div>');
```

Checked output profiles:
- Emit `.tsx` (idiomatic TSX): set your `-js` output to `.../index.tsx`
- Emit `.ts` (low-level): set your `-js` output to `.../index.ts`
- Emit `.jsx` (type-erased JSX): omit `-D genes.ts` and output `.../index.jsx`
- Emit `.js` (runtime calls): omit `-D genes.ts` and output `.../index.js`

Haxe validates intrinsic/component tags, exact props, callbacks, spreads, and
children before generation. TypeScript remains an independent consumer check
for `.tsx` and `.ts`, not the first typechecker.

For framework-neutral Hook authoring, `genes.react.React` adds allocation-free
`State`, `Optimistic`, and `ActionState` views, typed contexts and refs,
`useId` and `useSyncExternalStore`, checked effects and
cleanup callbacks, inline closed dependency packaging, and Haxe-side
component/custom-Hook placement checks. Import its module functions by name,
such as `import genes.react.React.useState`, and mark the exact module-level
function with `@:genes.reactComponent` or `@:genes.reactHook`; genes emits a
genuine analyzer-visible module export that calls React directly.
Static methods remain supported when a class has a real identity or host
contract, but an all-static shell is unnecessary. See
`docs/typescript-target/REACT_HOOKS.md`.

React 19 transport values are also framework-neutral. The versioned
`genes.react.flight.v19` package preserves native `Date`, `ArrayBuffer`, typed
array, `Map`, `Set`, and global `Symbol.for` identities while a reusable
macro-time validator checks primitives, React nodes, arrays, closed records,
null/undefined, and nested capabilities before output. Hosts such as Next.js or
Gutenberg may extend only unknown nominal capabilities through a closed policy;
Genes still rejects raw Promise, Symbol, function, broad, and unresolved
shapes. See
[React 19 Flight values](docs/typescript-target/REACT_FLIGHT_VALUES.md).

Source-preserving `.tsx` and `.jsx` profiles also recover the nested tree the
author wrote. Haxe may introduce one-use element locals while typing nested
HXX; Genes removes only compiler-owned, reorder-safe scaffolding, so this:

```haxe
return <div><span>{title}</span><Button label="Save" /></div>;
```

stays the same readable tree in generated TSX instead of becoming a sequence
of `let span`, `let Button`, and parent-element temporaries. Authored locals,
shared elements, and values that protect evaluation order remain explicit.
Typed `.ts` and classic `.js` keep their established ordered
`createElement(...)` lowering. See the “Canonical source JSX trees” section in
`docs/typescript-target/REACT_HXX.md` for the exact safety contract and tests.

React 19 async components returning `js.lib.Promise<genes.react.Element>` are
accepted after HXX validates the promised node type. Closed object abstracts
also retain their exact fields in component props and spreads; non-object
abstracts and wrong inner field types still fail in Haxe.

Callable components derive props from their Haxe argument. Generic wrappers use
`@:genes.jsxComponentProps(index)`, while `@:jsRequire` extern component classes
can use `@:genes.jsxComponentProps("fully.qualified.Props")`. Intrinsic event
contracts preserve the concrete element target (for example,
`ChangeEvent<InputElement>` on `<input>`), including contextual callback
typing at the HXX source position. Intrinsic `ref` is checked there too:
specialized tags receive their exact nullable element, other HTML and SVG tags
receive their safe family base, React 19 cleanup callbacks and closed ref
objects retain their host shape, explicit null remains distinct from omission,
and typed `createElement` uses React's `ComponentPropsWithRef` parity contract.

React 19 form actions are checked at the same boundary: `action` and
`formAction` accept either a string or a one-argument `FormData` callback whose
result is `Void | Promise<Void>`. Add
`-D genes.ts.jsx_import_source=react` to React 19 typed profiles so both TSX and
typed `createElement` output import the module-scoped `JSX` namespace. The same
define also protects classic `-D dts` declarations when a JavaScript profile
publishes `JSX.Element` types.

Inline markup rewriting is default-on in `-D genes.ts` builds. Disable it for a
build with `-D genes.react.no_inline_markup`, or for one class with
`@:jsx_no_inline_markup`. Outside TypeScript mode, `@:jsx_inline_markup`,
`-D genes.react.inline_markup`, and `-D genes.react.inline_markup_all` are
explicit opt-ins to the parser rewrite. Shared `JsxPlan` semantics then lower
the same tag, ordered props, fragment, and children intent to React-compatible
output. `yarn test:genes-ts:tsx` executes one identical Haxe source through
typed TSX, type-erased JSX, and classic JavaScript and compares its rendered
HTML.

The runtime namespace defaults to `react`. Set
`-D genes.react.jsx_runtime_module=<module>` for a compatible factory module,
or `=none` to reject profiles that require runtime calls with a stable,
source-positioned capability diagnostic before files are emitted.

See `docs/typescript-target/REACT_HXX.md`.

### React Fast Refresh in a dev server

React Fast Refresh (for example Vite with `@vitejs/plugin-react`) keeps React
state across an edit only when each runtime export of the changed module is a
component. Genes writes one Haxe module as one file, so a module with a
component and a class, an enum or a helper function makes the dev server
reload the page. Add `-D genes.react_refresh_modules` (TypeScript profile) to
the development build. Genes then writes such a module `X` as two files:

- `X.tsx`: only the `@:genes.reactComponent` functions (and type-only
  re-exports);
- `X.fields.tsx`: every other declaration.

Generated importers take each component from `X` and each other value from
`X.fields`. An edit of a component or of a helper then hot-updates the page
and keeps state. Hand-written TypeScript that imports a non-component value of
a split module must import it from `X.fields` (after `import "./X.js"`). See
`tests/react-refresh-modules/README.md` for the rules, the evidence and the
limits.

### Module previews in a development session

A development session can ask Genes to print only the edited module (a
module request) and publish it only when it equals a full build. The module
request leaves out the roots of the program, so it may leave out only the
roots that Genes reads from the full request: `--main`, class-name arguments
and `--macro include(...)` lines with literal arguments. Every other macro
that adds modules to the program must stay in the module request. See
`genes.incremental.ProgramRoots` and `tooling/README.md`.

Under every `-dce` mode a preview is refused when a full build may drop a
stored module's file or records (`module-may-leave`), including hand-written
extern-only modules and modules that define `genes.ts.Imports` holders. To know
which modules stay, Genes also reads Haxe's own list of the modules that each
module loads, because the typed code no longer names the class of an inline
function, an inline constant or a macro that it calls. Haxe writes these lists when `-D dump-dependencies`
is set, and Genes sets it in the requests that need them. The development
session gives `-D dump-path=<request folder>/haxe-dependencies`, so Haxe
writes both lists, the program's and its macro context's, into that folder,
and Genes deletes nothing there. A hand-run request without that define gets
a `dump-path` beside the request descriptor for the program's list, and the
macro context's list goes to `dump/macro` of the working folder (Haxe copies
the defines into its macro context before Genes runs); Genes deletes those
two files after it reads them and leaves the folders. See
`genes.incremental.HaxeDependencies`.

`genes.ts.Imports` makes a hidden extern class (a holder) for each import
that binds a name (`defaultImport`, `namedImport`, `namespaceImport`, and
helpers such as `genes.css.CssModule.imported`), and each module makes its
own holders (`Imports.sideEffect` makes no holder; its line maps to the
call). The import line of a holder in a module's source map names line 1,
column 0 of the file of the module that made the holder, not the call, so it
does not depend on the order in which Haxe types modules or functions. A
holder has no output file, but under every `-dce` mode a preview is refused
(`module-may-leave`) when its module no longer imports something that it
imported this way, because a full build no longer has that holder. The
reason names the module and the import.

Genes reads the Haxe arguments with the Haxe 4.3.7 option table
(`genes.incremental.HaxeArguments`), so `--macro=x` counts the same as
`--macro x`. An init macro given before `--macro genes.Generator.use()` can
make Haxe type a module from old text, so after a file change Genes refuses
the first request once, and the client sends it again. Give
`--macro genes.Generator.use()` first to avoid this extra request. An
argument that Genes cannot read counts as such an init macro.

A module request also compares what the plans of other modules read. With
React Fast Refresh, the edited component asks whether each imported
component module is split, and Genes builds the plan of that module to
answer. The facts that this plan reads (for example the field types of a
private typedef of the import) belong to the imported module, and each one
must equal the answer of the last full request. A typedef of the edited
module that writes facts at fields of another file, such as
`{ > Base.BaseProps, ... }`, must write the same facts as in the full
request (`foreign-facts-changed` otherwise): another module prints those
fields, and a preview prints only the edited module. For the same reason
the fields of other files that its typedefs copy must stay the same, also
without a fact (`foreign-fields-changed`): a module that extends such a
typedef writes its facts there.

A typedef that copies the fields of a generic typedef (`typedef Writer =
{> Frame<Tone>, w: Int}`) no longer changes how that typedef prints: the
generic declaration prints with its own type parameters (`value: T`), and
the copy prints its own field types (genes-f8vc.14.31).

## Async/await sugar (optional)

genes-ts includes an `@:async` + `await(...)` macro that emits native
`async`/`await` in classic Genes JavaScript and genes-ts TypeScript:

```haxe
import genes.js.Async.await;
import js.lib.Promise;

@:async
function plusOne(x: Int): Promise<Int> {
  final v = await(Promise.resolve(x));
  return v + 1;
}
```

Anonymous async functions lower to explicit syntax and also work under stock
Haxe JS. Named methods depend on the Genes printers' async semantic fact, so
they fail during typing when the Genes generator is disabled or absent instead
of emitting invalid JavaScript.

See `docs/typescript-target/ASYNC_AWAIT.md`.

## Importing existing JS/TS/TSX

Use `genes.ts.Imports` for ergonomic imports whose supported forms have paired
TS/classic lowering:

```haxe
import genes.ts.Imports;

final join:(a:String, b:String)->String =
  Imports.namedImport("node:path", "join");
```

The expected Haxe type is required: `Imports` generates a tracked ESM binding,
while strict TypeScript checks that boundary against the real module. See the
bidirectional `docs/typescript-target/INTEROP.md` cookbook and the complete
`docs/typescript-target/IMPORTS.md` helper reference.

## Typing + strictness

- Typing goals and escape-hatch rules: `docs/typescript-target/TYPING_POLICY.md`
- Nullability profiles:
  - Default: `strictNullChecks: true` (recommended for TS migration)
  - Optional: `strictNullChecks: false` + `-D genes.ts.no_null_union`
- Runtime profile:
  - Default: reflection-friendly
  - Opt-in: `-D genes.ts.minimal_runtime` (reduces reflection surface)

## Debugging + source maps

See `docs/typescript-target/DEBUGGING.md`.

## Examples

- `examples/typescript-target/` — minimal same-source TS/classic executable
  differential: `yarn build:example:genes-ts`
- `examples/todoapp/` — the same React Router + Express Haxe application as
  TypeScript/TSX (`yarn example:todoapp`) or direct classic ESM JavaScript
  (`yarn example:todoapp:classic`)

`yarn test:examples` owns every immediate directory under `examples/`, builds
both `ts-strict` and `classic-esm`, strictly checks their public type surfaces,
and runs both todoapp APIs. Add `--playwright` to execute the same browser
journeys against each runtime profile.

## dts2hx (.d.ts → Haxe externs)

dts2hx is the declaration-ingestion partner for npm packages. Its generated
externs remain ordinary Haxe APIs: genes-ts emits their precise TypeScript
imports, while classic Genes emits equivalent ESM JavaScript and declarations.
The blocking package-shape gate pins dts2hx 0.34.0, generates twice, forbids
weak generated types, and covers ESM, a typed subpath, conditional exports, and
class-shaped CommonJS `export =`. See `docs/typescript-target/IMPORTS.md`.

## ts2hx (TS/JS → Haxe, experimental)

ts2hx is an experimental TS/JS → Haxe subset translator and migration
scaffolder. Strict mode fails closed for constructs the translator knows it
cannot preserve; assisted mode records explicit losses. Exit success is not a
blanket semantic-equivalence certificate.

Its schema-v3 manifest grades the exercised semantic features, records the
exact TypeScript request plan, and names the required Haxe runtime profile. A
request-free translation may target standard Haxe JS; every effective ESM
request requires classic Genes or genes-ts and fails explicitly under the
wrong profile. The
`test:semantic-diff` requires the same event trace from original TypeScript,
translated classic JavaScript, and translated genes-ts output. This is bounded
subset evidence—not a claim that arbitrary TypeScript can be translated.

Workflows:
- **Standalone**: supported TS/JS subset → Haxe-for-JS → JS (classic Genes) or TS (genes-ts)
- **Roundtrip**: selected TS → Haxe → TS (genes-ts) → JS (tsc) differential harness

Docs:
- `docs/ts2hx/USAGE.md`

Tests:

```bash
yarn --cwd tools/ts2hx test
```

## Security (secret scanning)

This repo includes a local + CI secret scan using **gitleaks** (pinned).

```bash
yarn test:secrets
```

See `docs/SECURITY.md`.

## Defines (genes-ts)

- `-D genes.ts` — emit TypeScript instead of JS.
- `-D genes.ts.no_extension` — emit extensionless import specifiers (bundler-first). Default is explicit `.js` specifiers.
- `-D genes.ts.no_null_union` — erase `Null<T>` → `T | null` unions in TS output (recommended when compiling with `strictNullChecks: false`).
- `-D genes.ts.dynamic_unknown` — map `Dynamic` to `unknown` instead of `any` (opt-in stricter interop).
- `-D genes.ts.minimal_runtime` — opt into minimal runtime / no-reflection output.
- `-D genes.library` — retain `@:genes.library` public roots and their
  signature-reachable public graph. Classic output also requires `-D dts`.
- `-D genes.ts.jsx_classic` — when emitting `.tsx`, also emit `import * as React from "react"` so the output compiles under TypeScript `jsx: "react"` (classic runtime). Default expects `jsx: "react-jsx"`.
- `-D genes.ts.jsx_import_source=<module>` — when typed output or classic
  `-D dts` declarations contain an unqualified `JSX` type, import that module's
  `JSX` namespace. Use `react` with React 19; unrelated modules receive no
  import.
- `-D genes.react_refresh_modules` — split React modules into `X.tsx`
  (components) and `X.fields.tsx` (everything else) for React Fast Refresh;
  see [React Fast Refresh in a dev server](#react-fast-refresh-in-a-dev-server).

React/markup:
- `-D genes.react.no_inline_markup` — disable the default inline-markup rewrite.
- `@:jsx_no_inline_markup` — disable inline markup for one class.
- `-D genes.react.inline_markup` / `@:jsx_inline_markup` — opt in outside `-D genes.ts`.
- `-D genes.react.inline_markup_all` — force-enable inline markup globally.
- `-D genes.react.jsx_runtime_module=<module>` — namespace exposing compatible
  `createElement` and `Fragment` runtime/type contracts (default: `react`);
  `none` explicitly disables profiles that require the namespace.

Classic Genes mode (JS output) also supports:
- `-D dts` — emit `.d.ts` alongside the generated `.js`.
- `-D genes.no_extension` — extensionless import specifiers for JS output.

## Development

- `npm test` (Genes baseline tests)
- `npm run test:acceptance` (compiler + todoapp acceptance gate)
- `npm run test:ci` (CI-equivalent local run; includes secret scan)
- `npm run test:matrix:api` (TS6 Program/TypeChecker bridge)
- `npm run test:matrix:generated` (curated generated output on TS5/TS6/TS7)
- `npm run test:template-literals` (native TS inference + classic runtime parity)
- `npm run test:leading-comments` (leading block comments in TS and classic output)
- `npm run test:interop:module-shapes` (strict npm declaration/runtime shapes)
- `npm run test:library-profile` (default DCE vs matched TS/classic library APIs)
- `npm run test:genes-ts`
- `npm run test:genes-ts:minimal`
- `npm run test:genes-ts:full`
- `npm run test:genes-ts:tsx`
- `npm run test:genes-ts:snapshots` (or `UPDATE_SNAPSHOTS=1 npm run test:genes-ts:snapshots`)
- `npm run test:genes-ts:sourcemaps`
- `npm run test:examples` (every checked-in example under TS and classic JS)
- `npm run test:todoapp` (todoapp API smoke)
- `npm run test:todoapp:e2e` (todoapp API + Playwright E2E; Playwright specs are authored in Haxe)

Snapshot fixtures live under `tests/genes-ts/snapshot/` (each case has `src/`, `intended/`, and `out/`).

## Generated output directories (recommended)

genes-ts writes output wherever you point `-js <path>`. Recommended conventions:

- `src-gen/` — generated TypeScript source (`.ts` / `.tsx`) from genes-ts (usually gitignored).
- `dist/` — compiled/bundled runtime artifacts (JS + `.d.ts` + assets).
- `dist-ts/` — optional *checked-in* copy of the generated TS source (best for examples/audits, not daily builds).

## Publishing

Public compiler releases are automatic after the complete `main` CI graph
passes. Semantic-release derives the version from Conventional Commits, tags
the exact tested commit, and publishes a deterministic, immutable GitHub
Release. It does not create or push a release commit through protected `main`.

Build the development Haxelib package used by local consumer tests:

```bash
yarn submit:zip
```

That ZIP contains development sentinel metadata and is not a public release
candidate. It exports tracked bytes from `HEAD`, so package changes must be in
a commit before this command can validate them; uncommitted working-tree edits
are excluded. Maintainers should read
[`docs/RELEASING.md`](docs/RELEASING.md) for SemVer selection, artifact
provenance, host controls, and partial-publication recovery.

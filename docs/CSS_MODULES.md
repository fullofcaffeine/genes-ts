# Closed CSS Module types

Genes can import a CSS Module as an exact Haxe object type while leaving all CSS
behavior with the application's normal processor and bundler.

This feature is useful in any Haxe-to-JavaScript or Haxe-to-TypeScript host. It
contains no Next.js assumptions; NextJsHx, WordPressHx/Gutenberg, Vite-based
projects, and other hosts can build their own placement and development rules
on the same small contract.

## What problem this solves

Typical TypeScript projects often describe CSS Modules with a broad declaration:

```ts
declare module "*.module.css" {
  const styles: Record<string, string>
  export default styles
}
```

That declaration accepts `styles.misspelled` because it claims every string is a
possible key. A hand-written closed declaration is safer, but then a person has
to keep the stylesheet, TypeScript declaration, and Haxe type synchronized.

Genes uses one processor-produced manifest instead. Here, a **manifest** means
a small JSON file that records the exact exported keys plus the source,
processor, configuration, and hashes that produced them. If a stylesheet
changes without a new manifest, tooling rejects the stale data.

The final processor identity must describe the implementation that ran. A
package version, registry checksum, or declared dependency graph cannot prove
that fact after local bytes or runtime resolution change. Tooling captures a
bounded installed package closure and, on reviewed Node 26.1+
runtimes, can execute one fixed internal adapter from a private copy of those
exact bytes. Undeclared, ambient, outside, custom-scheme, or native-addon module
loads release no result. The
[protocol guide](../tooling/css-modules/v1/README.md#installed-closure-evidence)
defines the exact module, filesystem, runtime, and trusted-code boundary.

## Why Genes does not parse the stylesheet

Reading `.card` selectors looks simple until real CSS Module behavior enters the
picture. `:global`, `composes`, escaped selectors, naming options, preprocessors,
and plugins can all change the JavaScript object's keys.

The configured CSS Modules processor is the only honest authority for those
keys. Genes validates the exact list it reports; it does not build a second CSS
parser that could disagree with the application.

## Reusable manifest providers

Tooling includes two optional provider subpaths. Both return a checked version
one manifest and write no files.

For a pinned PostCSS Modules project, install these exact optional peers:

```bash
npm install --save-exact \
  postcss@8.5.25 \
  postcss-modules@9.0.1 \
  postcss-selector-parser@7.1.6
```

Then call the fixed provider:

```ts
import { createPostcssModulesManifest } from
  "@genes-ts/tooling/css-modules/postcss-modules"

const manifest = await createPostcssModulesManifest({
  projectRoot,
  entry: "styles/card.module.css",
  binding,
  configuration: {
    generateScopedName: "app_[name]__[local]",
    scopeBehaviour: "local",
    exportGlobals: false,
    hashPrefix: "app",
  },
})
```

The configuration is data only. The provider never imports an application
PostCSS file or executes an application callback.

The host reads the entry file first. A fresh admitted child can request only
relative `.css` composition inputs below the project root. The host reads those
files under fixed path, file, byte, depth, and retry limits. It then starts a
new admitted child with the expanded inert file map.

The child cannot read the project checkout. It sees only the copied processor
packages, fixed adapter, and supplied stylesheet text. The host checks every
input again before it returns the manifest. A changed or removed file rejects
publication.

The private child request carries exact UTF-8 source bytes as canonical base64,
so JSON escaping does not reduce the documented 8 MiB source allowance. The
child rechecks each decoded file and the aggregate byte limit. The final
complete child then runs one normal processor pass and one marker pass,
regardless of the number of composition inputs. The normal pass owns the
runtime export keys. The marker pass distinguishes local and global selectors
and ties each key to an exact source location. Classless ICSS exports,
incomplete inputs, and ambiguous ownership fail closed.

`processorIntegrity` is the SHA-256 identity of the copied adapter and complete
installed package closure that ran. It is not a registry checksum. A local
same-version patch therefore gets a different identity.

`configurationSha256` covers only the normalized four-field policy above. It
does not include source bytes, package bytes, absolute paths, or lock data.
Those facts have separate owners.

For one exact per-file TypeScript declaration, install the other optional peer:

```bash
npm install --save-exact typescript@6.0.3
```

Then call the declaration adapter:

```ts
import { createTypeScriptDeclarationManifest } from
  "@genes-ts/tooling/css-modules/typescript-declaration"

const manifest = await createTypeScriptDeclarationManifest({
  projectRoot,
  entry: "styles/card.module.css",
  declaration: "styles/card.module.css.d.ts",
  binding,
})
```

The declaration must contain one `declare const` with a direct object type.
Every member must be required, named, `readonly`, and exactly `string`. The
second statement must default-export that constant.

Wildcard modules, imports, records, index signatures, mapped types, property
initializers, optional properties, mutable properties, duplicate keys, and
other value types fail. The adapter parses with measured TypeScript 6.0.3 in a
fresh child. TypeScript does not load in the host process.

The provider subpaths require the package's reviewed Node 26.1+
runtime. The core `@genes-ts/tooling/css-modules` path loads no optional
processor.

## Tested authoring flow

The maintained fixture uses this authored Haxe module:

```haxe
package css_module_companions;

import genes.css.CssModule.imported;

@:genes.moduleFunction("classNames")
function classNames():String {
  final styles:CardStyles =
    imported("./card.module.css", "styles");

  return [
    styles.card,
    styles.title,
    styles.errorState,
    styles.element,
    styles.hxButton
  ].join("|");
}
```

The named import keeps this API as a Haxe module function instead of an
all-static shell class. The explicit `:CardStyles` is part of the safety
contract. It lets Haxe offer completion and lets `imported` verify that the
generated companion belongs to this Haxe module and this exact stylesheet.

The same tooling result also includes a precise declaration for the real CSS
import. For `card.module.css`, the host publishes `card.module.d.css.ts` beside
the admitted CSS Module and enables TypeScript's `allowArbitraryExtensions`
option. This is TypeScript's exact lookup convention for a non-TypeScript file
extension. A common wildcard declaration such as `Record<string, string>` is
not enough for strict TypeScript: it permits arbitrary keys but does not prove
that required keys such as `card` exist. The generated per-file declaration
derives those required keys from the same processor-owned manifest:

```ts
declare const styles: {
  readonly "card": string
  readonly "error-state": string
  readonly "title": string
}

export default styles
```

The processor reports the runtime key `error-state`. Tooling generates the
friendlier Haxe field `errorState` with `@:native("error-state")`, so the source
stays pleasant without changing the JavaScript property.

Projects that keep Haxe modules at the classpath root are supported too. Such a
project may use `Main` and `CardStyles` without inventing a package solely for
this feature; the generated companion simply omits the `package` line.
Qualified names are checked as real Haxe names, including rejecting a language
keyword as a package segment, so tooling cannot generate an invalid line such
as `package import;`.

The public manifest rules and the tooling runtime enforce the same safety
limits. Text values are capped at 16,384 characters, and stylesheet line and
column numbers must fit safely in JavaScript's exact integer range. Hosts can
therefore validate a manifest before storing it without accepting data that the
tooling would reject later.

The recorded `source.entry` must itself end in `.module.css`, and it must appear
in the hashed input list. This prevents a manifest from hashing an unrelated
file while claiming that its class names still describe the stylesheet.

The three binding paths must also agree. `generatedModule` names the generated
JavaScript or TypeScript module, `request` is the relative CSS import written in
that module, and `hostModulePath` is where the host exposes that CSS file.
`generatedModule` must be the slash-separated form of the Haxe owner—for
example, `app.Main` becomes `app/Main`. After allowing for the host's output-root
prefix, resolving the request from that module must produce the host CSS path.
Tooling rejects a declaration candidate placed somewhere TypeScript would never
inspect for the emitted import.

The companion must also have its own Haxe module name. For example, an owner
named `app.Card` may use `app.CardStyles`, but it may not also use `app.Card` as
the companion. Two different Haxe files cannot safely own the same module path;
tooling rejects that setup before it can hide or replace the authored component.

Portable manifest paths use project-relative forward-slash spelling and reject
colons as well as backslashes. This keeps a value such as
`C:/card.module.css` from becoming a drive path when a manifest moves from a
POSIX host to Windows.

JSON Schema checks the portable JSON shape and basic bounds. Some meaning
depends on comparing several entries and remains a tooling check: duplicate
source paths and duplicate export names are rejected. Incoming array order is
accepted and normalized byte-for-byte before hashing and generation, so a host
does not need to pre-sort processor output to get deterministic artifacts.

## Actual generated TypeScript

The fixture currently emits the following CSS-related implementation. The
snippet leaves out only the source-map trailer:

```ts
import __genes_import_styles from "./card.module.css"
import {Register} from "../genes/Register.js"
import type {CardStyles} from "./CardStyles.js"

export function classNames(): string {
  const styles: CardStyles = __genes_import_styles;
  return [styles.card, styles.title, styles["error-state"], styles.__element, styles._hx_button].join("|");
}
export function exportedStyles(): CardStyles {
  return __genes_import_styles;
}
```

The `Register` import is part of the current shared Genes support graph; the
CSS Module feature adds only the default CSS import and the type-only companion
import.

The generated companion's public shape is this closed TypeScript type:

```ts
export type CardStyles = {
  __element: string,
  _hx_button: string,
  card: string,
  "error-state": string,
  title: string
}
```

Strict TypeScript independently accepts `styles.card` and rejects
`styles.missing`. Haxe has already performed the same missing-field check before
this TypeScript exists.

## Actual generated classic JavaScript

The same Haxe source currently emits the following CSS-related implementation.
The snippet leaves out its copied Haxe documentation and source-map trailer:

```js
import __genes_import_styles from "./card.module.css"
import {Register} from "../genes/Register.js"

export function classNames() {
  const styles = __genes_import_styles;
  return [styles.card, styles.title, styles["error-state"], styles.__element, styles._hx_button].join("|");
}
export function exportedStyles() {
  return __genes_import_styles;
}
```

There is no runtime companion import, CSS registry, wrapper object, or Genes
styling runtime. The host's ordinary CSS loader supplies the imported object.

In the source map of the generated file, the CSS import line maps to line 1,
column 0 of the Haxe file of the module that uses the import, not to the
string literal. This position is the same in every build, so a warm
compilation server and a cold build write the same map, whichever call Haxe
types first.

## Actual classic declaration output

Classic JavaScript can still serve TypeScript callers. With `-D dts`, the same
fixture emits this declaration for its two public module functions:

```ts
import {CardStyles} from "./CardStyles.js"

export const classNames: () => string
export const exportedStyles: () => CardStyles
```

`CardStyles.d.ts` contains the same finite keys shown in the TypeScript section
above. A separate strict TypeScript consumer calls `exportedStyles()`, accepts
`card` and `"error-state"`, and rejects `missing`. This checks the classic
declaration emitter itself; the TypeScript-profile declaration is not allowed
to stand in for it.

## What the tooling API does

Hosts call:

```ts
import {
  generateCssModuleCompanion,
  type CssModuleExportsManifestV1,
} from "@genes-ts/tooling/css-modules"

const candidate = generateCssModuleCompanion({
  projectRoot,
  manifest,
})
```

The function returns both proposed generated files in memory: the Haxe
companion and exact per-file TypeScript declaration. It also returns the checked
manifest and fingerprint, plus the mapping from friendly Haxe fields to
JavaScript keys. It deliberately does not write anything. The calling tool can
inspect the result and publish both files together with its other generated
files only after the whole build succeeds.

The complete version-one JSON shape is documented and validated by
[`tooling/css-modules/v1/exports.schema.json`](../tooling/css-modules/v1/exports.schema.json).
The protocol guide explains every field and the ownership boundary in
[`tooling/css-modules/v1/README.md`](../tooling/css-modules/v1/README.md).

## Useful failures

Examples of early failures include:

- `GENES-CSS-MODULE-TYPE-009` — the Haxe value has no generated companion type;
- `GENES-CSS-MODULE-BINDING-010` — the companion belongs to another module or stylesheet;
- `GENES-CSS-MODULE-MANIFEST-STALE-004` — an input file no longer matches its recorded hash;
- `GENES-CSS-MODULE-NAME-COLLISION-006` — two runtime keys would become the same Haxe field;
- `GENES-CSS-MODULE-PROVIDER-016` — a fixed processor request, input, or result is outside the supported provider contract;
- `GENES-CSS-MODULE-DECLARATION-017` — a per-file declaration is broad, invalid, or unrelated to the entry;
- the normal Haxe `has no field ...` error — application code used a class name the processor did not report.

Each compiler-side error points into the authored Haxe call or field access.
Tooling failures name the manifest or source fact that needs repair.

CSS keys beginning with `__` or `_hx_` receive a friendly Haxe alias plus
`@:native`, just like dashed keys. Genes reserves those prefixes for internal
Haxe runtime details, so keeping them as Haxe field names could weaken a closed
public type. The JavaScript property itself remains unchanged.

A key made only from punctuation also gets a predictable Haxe name. For
example, `$` becomes `css24` and `--` becomes `css2d2d`; the digits are the
ASCII character codes written in hexadecimal. `@:native` still preserves the
exact JavaScript key. If this spelling collides with another class name,
generation stops and reports both names instead of inventing a numbered suffix.

Version one rejects an exact JavaScript key wrapped in square brackets, such as
`[foo]`. Genes already uses that `@:native` spelling to mean a computed property
access (`styles[foo]`) rather than the literal key `styles["[foo]"]`. Rejecting
the key is safer than silently generating code that reads a different property.

The companion metadata is a consistency check, not a security seal. A developer
could imitate it in a hand-written typedef. The host remains responsible for
publishing only tooling-generated companions from its owned output area. An
unmarked hand-written lookalike is rejected immediately.

## Evidence and independent checks

Run the complete focused proof with:

```bash
yarn test:css-module-companions
```

The fixture deliberately uses different owners for expected and actual results:

1. a hand-reviewed JSON file states the expected class keys;
2. pinned `postcss-modules` independently reports its keys;
3. a fixed adapter loads pinned `postcss-modules` only in a fresh admitted
   child, and its measured copied package closure supplies `processorIntegrity`;
4. Genes tooling generates the Haxe companion and exact TypeScript declaration
   from that processor manifest;
5. Haxe checks valid and invalid field access;
6. strict TypeScript checks the generated closed type;
7. Genes emits TypeScript plus classic JavaScript, including the classic
   `.d.ts` declaration consumed by TypeScript callers;
8. pinned esbuild loads and runs both generated programs through a controlled
   CSS Modules loader;
9. the object available to the running JavaScript must contain all five
   reviewed keys and string values.

The expected keys are never generated by the companion generator and compared
back to itself.

## Current scope

The manifest and companion generator stay useful in a one-shot build. A
long-running host can also compose them with `@genes-ts/tooling/session` for a
safe warm edit loop.

- hosts supply an exact manifest from a processor they selected and pinned;
- exact keys wrapped in square brackets are rejected for the reason above;
- tooling checks and generates one Haxe companion plus one exact TypeScript
  declaration candidate;
- the compiler checks the binding and emits an ordinary default import;
- both output profiles and a real loader are proven.
- a host session can prepare the companion before Haxe typing, keep one
  compatible Haxe server warm, validate the complete private candidate, and
  publish the companion plus generated target files together;
- failed CSS parsing, missing Haxe fields, strict TypeScript failures, or loader
  disagreement keep the previous accepted files byte-for-byte.

Genes still does not provide automatic processor discovery or decide a host's
watch list. The host must watch the authored stylesheet, binding data,
processor configuration, lock identity, and every processor-reported input.
Declare such an input with `impact: { rebuild: true, keepCache: true }` when
it reaches Haxe only through the prepared companion and no macro reads it.
Then a stylesheet edit reuses the one owned Haxe server; without the flag,
each edit starts a new server. Leave the flag off if a macro reads the
stylesheet, lists its folder, or starts a tool that reads it.

An edit that changes the companion is still not a fast warm edit. The
companion digest is a Haxe define, so Haxe types the whole program again in
a new set of caches, and the server keeps those caches until it stops: about
three caches for each new digest (20 caches and a server of 450 to 870 MB
after six digests on the small compiler-server fixture, two runs).
genes-f8vc.23 tracks a bound.
Direct editor navigation from a Haxe field to the CSS selector is also not yet
promised. Published generated Haxe companions do keep a stable source-map path
when the host uses the same private and public relative path.

The generic last-good promise covers the files that the session owns. If a
framework dev server independently watches the original `.module.css`, it may
observe a broken edit before the new Haxe generation is accepted. The later
framework adapter must state and test whether it serves a staged stylesheet or
reconciles its server around accepted generations. Genes does not silently copy
CSS or change the framework's module identity.

NextJsHx integration is also separate. NextJsHx must prove that the import lands
in the correct native module, production Next builds it, development edits are
safe, and a browser receives the expected style. Those are Next-specific facts;
they do not belong in this reusable Genes implementation.

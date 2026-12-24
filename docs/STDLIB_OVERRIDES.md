# JavaScript standard-library overlays

Genes normally compiles the standard library shipped with the selected Haxe
version. A small number of JavaScript-specific standard-library
implementations can, however, erase type evidence that Genes needs to produce
honest strict TypeScript. In that case the Genes distribution may carry a
narrow, reviewed source overlay.

An overlay is not a general way to patch Haxe. It is a complete
platform-specific Haxe module whose provenance and exact edits are recorded in
[`config/stdlib-overrides.json`](../config/stdlib-overrides.json).

## Why Genes owns this kind of correction

Haxe is the language frontend and standard-library foundation under Genes.
Genes is the compiler distribution that an application installs with Lix:

```hxml
-lib genes-ts
```

Forking and redistributing the complete Haxe compiler to change one
JavaScript-only standard-library implementation would make users consume a
custom parser, typer, macro runtime, optimizer, every target library, and every
future Haxe maintenance change. That ownership is much larger than the actual
problem.

Genes instead owns a target-specific module when all of these are true:

- the issue is in a Haxe JavaScript standard-library implementation;
- the correction is needed for Genes' honest TypeScript or JavaScript surface;
- the behavior can be expressed as ordinary Haxe source;
- classic JavaScript behavior remains compatible; and
- the exact upstream file and local edits can be pinned and tested.

A Haxe change is still the right owner for parser, typer, inlining, DCE, macro
API, or shared cross-target behavior that a Genes source overlay cannot
represent.

## Why the filename ends in `.js.hx`

Genes can emit TypeScript-readable source, but Haxe still runs its JavaScript
target in both Genes output profiles:

```text
Haxe JavaScript target
        |
        +-- Genes TypeScript-readable profile  -> .ts
        |
        `-- Genes classic JavaScript profile   -> .js
```

Haxe's platform-specific module convention therefore uses `js`:

```text
src/haxe/io/Bytes.js.hx
```

It is not `Bytes.ts.hx`. `ts` is not the active Haxe platform, so Haxe would
not select that file.

`haxelib.json` exposes Genes' `src/` directory. When `-lib genes-ts` is
resolved, that classpath precedes Haxe's own standard library. On the
JavaScript target, Haxe resolves `haxe.io.Bytes` to the earlier
`haxe/io/Bytes.js.hx`. Both Genes profiles therefore consume the same typed
source and may choose different output syntax without changing its meaning.

## Relationship to Reflaxe compilers

The ownership idea follows the established Reflaxe family pattern: a compiler
distribution may ship a small target standard library instead of requiring a
fork of all Haxe. Reflaxe.Ruby and Reflaxe.Elixir author replacements under
target `_std` directories. Reflaxe's package builder then flattens colliding
modules to `.cross.hx`, because those compilers run through Haxe's custom
`cross` target and must bootstrap their own target classpaths.

Genes does not copy that machinery because Genes remains a Haxe JavaScript
target. Haxe already provides the exact selection mechanism Genes needs:
`.js.hx` plus the normal `-lib genes-ts` classpath. Using the native mechanism
is smaller, easier to inspect, and works the same from a source checkout and a
packaged Haxelib/Lix dependency.

The borrowed principle is:

> Keep a target-library correction inside the compiler distribution that owns
> that target.

The implementation differs because Reflaxe's targets are `cross`, while
Genes' target is `js`.

## Preserve the standard library's DCE behavior

Classpath selection changes more than the source location shown in a stack
trace. Haxe's default `-dce std` mode uses that location as compiler evidence:
classes loaded from Haxe's own standard-library directories are eligible for
field-level dead-code elimination.

A Genes overlay is loaded from the installed `genes-ts/src/` classpath instead.
Without an explicit marker, Haxe treats the copied class like an ordinary
library class and keeps all of its fields. That can expose helpers which the
official stdlib build would have removed:

```haxe
// Complete copied module, now outside Haxe's std/ directory.
@:coreApi
class Bytes {
  public inline static function fastGet(
      b:BytesData, pos:Int):Int {
    return untyped b.bytes[pos];
  }
}
```

With `-dce std`, the unmarked overlay can emit an unused `fastGet` method:

```ts
static fastGet(b: ArrayBuffer, pos: number): number {
  return b.bytes[pos]!;
  //     ~~~~~~~ TS18048: b.bytes may be undefined
}
```

The problem is not that this read needs a new assertion. The method was absent
from the equivalent official-stdlib output because no application code used
it. Genes restores that packaging behavior with Haxe's own DCE metadata:

```haxe
@:dce
@:coreApi
class Bytes {
  // Complete upstream implementation.
}
```

Haxe's DCE implementation treats a class carrying `@:dce` the same way, for
eligibility purposes, as a class loaded from its stdlib directories. Used
fields remain available; unused fields are pruned. The corrected TypeScript
therefore contains the used `toHex` implementation and no `fastGet`
declaration.

This is part of the generic overlay contract, not a `Bytes`-specific compiler
rule. When a future complete module contains classes that relied on std-path
DCE, the overlay must add `@:dce` to those classes as a separately declared
manifest edit and prove the expected used/unused field shape under
`-dce std`.

An explicit downstream call to `Bytes.fastGet` remains deliberately
fail-closed. Inlining erases the helper identity before Genes sees the typed
tree, so the generated optional-cache read still receives TS18048. DCE removes
only genuinely unused code; it must not hide an unsafe operation that the
program actually requests.

## The `haxe.io.Bytes` case

Haxe's JavaScript `String.charCodeAt` returns `Null<Int>`. That is correct for
an arbitrary index because an out-of-range read can have no character.

`Bytes.toHex` has a stronger local invariant. It walks every valid index of the
fixed string `"0123456789abcdef"`:

```haxe
var chars = [];
var str = "0123456789abcdef";

for (i in 0...str.length)
  chars.push(str.charCodeAt(i));
```

Without an annotation, Haxe 4.3.7 infers `chars` as `Array<Null<Int>>`. Later,
`StringBuf.addChar(c:Int)` and `String.fromCharCode(code:Int)` are inlined.
The final typed tree contains nullable array reads inside raw JavaScript
syntax, but no longer contains the original `Int` parameter. Genes must not
reconstruct a type from the strings `"String.fromCharCode"` or
`"String.fromCodePoint({0})"` because user code can reproduce those strings
without the missing typed contract.

The unannotated generated TypeScript is therefore honestly rejected:

```ts
const chars: (number | null)[] = [];
chars.push(HxOverrides.cca(str, i));

s_b += String.fromCodePoint((chars[c >> 4] ?? null));
s_b += String.fromCodePoint((chars[c & 15] ?? null));
//                         ^ number | null is not assignable to number
```

The overlay records the invariant where the lookup table is constructed:

```diff
-var chars = [];
+var chars:Array<Int> = [];
```

Now an ordinary typed Haxe boundary survives:

```text
source argument                         destination parameter
str.charCodeAt(i): Null<Int>  ------->  Array<Int>.push(value:Int)
```

Genes' existing boundary plan can represent that exact Haxe-accepted
conversion:

```ts
const chars: number[] = [];
chars.push(
  Register.unsafeCast<number>(HxOverrides.cca(str, i))
);

s_b += String.fromCodePoint(chars[c >> 4]!);
s_b += String.fromCodePoint(chars[c & 15]!);
```

`Register.unsafeCast<number>` does not convert, validate, or clone the value.
It is a runtime identity function: it evaluates its input once and returns the
same JavaScript value. The generic argument documents for TypeScript that Haxe
accepted this exact `Null<Int>` expression at this exact `Int` parameter.

The later `!` operators express a different fact. The array's declared element
type is already `number`; `noUncheckedIndexedAccess` adds `undefined` because
TypeScript cannot prove that the two calculated indexes exist. Haxe's fixed
lookup-table construction establishes that presence for this code.

Classic JavaScript erases both Haxe types and TypeScript-only assertions. It is
unchanged:

```js
const chars = [];
chars.push(HxOverrides.cca(str, i));

s_b += String.fromCodePoint(chars[c >> 4]);
s_b += String.fromCodePoint(chars[c & 15]);
```

## Provenance and drift protection

Haxe classpath replacement works at module granularity, so Genes must carry the
complete `Bytes` implementation even though its data-typing correction is one
line. The local module also has a class-level `@:dce` packaging marker because
moving the source outside Haxe's `std/` directory otherwise changes default
dead-code elimination.
The manifest prevents that copy from becoming a silent standard-library fork.
Each entry records:

- canonical Haxe source repository;
- Haxe version and source revision;
- original source path and SHA-256;
- pinned formatter version and formatter-canonical SHA-256;
- local overlay SHA-256; and
- every allowed exact replacement, count, and semantic reason.

The generic gate materializes the exact declared Haxe Git revision, reads the
upstream module from that authenticated tree, and also requires the active Haxe
distribution to contain those exact bytes. It verifies the selected formatter
version, formats a temporary copy, applies only the declared replacements, and
requires byte-for-byte equality with the checked-in overlay. It also requires
set equality between the manifest and every `src/**/*.js.hx` file, including
top-level modules such as `src/String.js.hx`, so an unregistered copied module
cannot bypass provenance review.

Today every `.js.hx` file under `src/` is a reviewed standard-library overlay.
If Genes later needs a platform-specific project module that does not replace
Haxe standard-library source, its path must be given an explicit, separately
reviewed exclusion rather than becoming an invisible exception to this
inventory.

If the selected Haxe version changes, the gate fails before compilation. A
contributor must review the new upstream module and update the provenance;
blindly refreshing hashes is not an acceptable upgrade.

## Adding another overlay

Use this sequence:

1. Prove that the issue belongs to a JavaScript stdlib module and cannot be
   solved from typed evidence already available to Genes.
2. Create a focused Genes Bead and isolated worktree.
3. Copy the exact module selected by the pinned Haxe JavaScript target: its
   JavaScript `_std` implementation, or the shared `std/` module when there is
   no target-specific implementation. The manifest must name that exact module.
4. Format it with Genes' pinned Haxe formatter.
5. Save it as `src/<module path>.js.hx`.
6. Restore std-path DCE semantics for every copied class that needs them,
   normally with Haxe's compiler-authored class-level `@:dce` metadata. Record
   this as an exact manifest edit; do not compensate with `-dce full`.
7. Make the smallest semantic edit.
8. Add one manifest entry with the exact provenance and replacements.
9. Add a task-specific fixture. The manifest proves source provenance; the
   fixture must prove why the edit is correct.
10. Include a fail-closed control showing that Genes did not gain a broad
   string-, name-, position-, or generated-text rule.
11. Verify TypeScript 5/6/7, classic JavaScript parity, standard-Haxe runtime
    behavior, source maps, compiler-server cold/warm behavior, and packaged
    Haxelib/Lix selection. The package check must install the exact generated
    ZIP into an isolated local Haxelib repository and compile through
    `-lib genes-ts` using Lix's selected Haxe toolchain and default
    `-dce std`; a manually supplied package classpath or `-dce full` is not
    equivalent evidence. GameCarry pins the reviewed merge commit through its
    ordinary Lix descriptor after the PR merges.
12. Run the focused neighboring tests and the full repository gate.

Run the generic contract and the `Bytes`, `UnicodeString`, and `EReg`
contracts with:

```sh
yarn test:stdlib-overrides
```

The fixture and its expected evidence are described in
[`tests/stdlib-overrides/README.md`](../tests/stdlib-overrides/README.md).

Prepared by the GameCarry agent.

## UTF-8 validation without an optional cache

`UnicodeString.validate(bytes, UTF8)` checks bytes before an application
decodes them. Haxe's shared implementation uses `Bytes.fastGet` on a backing
buffer. Inlining removes the helper identity, leaving an optional `data.bytes`
read in TypeScript. The validator knows the buffer is initialized; an arbitrary
JavaScript buffer does not have that guarantee.

The JavaScript overlay keeps Haxe's validation algorithm and replaces its
seven reads with `b.get(pos++)`. This typed API reads the same bytes through
the existing `Bytes` object. It needs no cache-presence assertion or new
compiler rule. The loop still checks every index against the byte length.
Malformed sequences return `false`; `RawNative` remains unsupported.

The complete module is pinned to Haxe 4.3.7. Its other methods are unchanged,
and `@:dce` preserves default pruning of unused abstract implementation fields.
The manifest records each edit and verifies the shared source from the exact
Haxe revision. This is a JavaScript implementation choice, not a change to
Haxe's cross-target UTF-8 contract.

The existing stdlib fixture checks valid scalar boundaries, overlong encodings,
surrogates, invalid continuation bytes, truncation, and mixed Unicode text.
It compares standard Haxe, classic Genes and strict TypeScript runtimes.
The byte-cache negative fixture still rejects raw reads from fresh buffers.

## Substring matches without a hidden null

`EReg` is Haxe's regular-expression class. The syntax `~/b+/` creates one. Its
JavaScript implementation stores the last match and the searched string as two
extra properties, `m` and `s`, on the JavaScript `RegExp` object. Haxe declares
both as always present:

```haxe
@:native("RegExp")
private extern class HaxeRegExp extends js.lib.RegExp {
  var m: js.lib.RegExp.RegExpMatch;
  var s: String;
}
```

That declaration is not true at runtime. A new `RegExp` has neither property,
and `exec` stores `null` in `m` when it finds nothing. Genes prints the type
that is true:

```ts
declare r: (RegExp & { m?: RegExpExecArray | null; s?: string });
```

Most `EReg` methods test `m` before they use it, and TypeScript accepts them.
Three methods in Haxe 4.3.7 do not have a local test for the value that they
use.

`matchSub(s, pos, len)` searches one part of a string. Without the global `g`
flag it searches a copy of that part, and then moves the stored position back
into the complete string:

```haxe
var b = match(len < 0 ? s.substr(pos) : s.substr(pos, len));
if (b) {
  r.s = s;
  r.m.index += pos;
}
```

`match` returns `true` only after it stores a match, so the write is safe. But
that fact is in the body of another method. A `Bool` has no link to `r.m` in
the typed Haxe program or in TypeScript:

```ts
const b_1: boolean = this.match(/* ... */);
if (b_1) {
  this.r.s = s;
  this.r.m.index += pos;
  // TS2533: Object is possibly 'null' or 'undefined'.
}
```

`matchedLeft()` and `matchedRight()` test `m` but then read `s`:

```ts
if (this.r.m == null) {
  throw Exception.thrown("No string matched");
};
return HxOverrides.substr(this.r.s, 0, this.r.m.index);
// TS2345: 'string | undefined' is not assignable to 'string'.
```

A small program does not always show these errors. Haxe removes unused
`EReg` methods, so only a program that reaches `matchSub`, `matchedLeft`, or
`matchedRight` fails. `EReg.map` calls `matchSub`.

### Why this is a source edit and not a compiler rule

Genes could only accept the old code with an assertion, for example
`this.r.m!.index`. To add one, the compiler would have to know that a `true`
result of the method named `match` means that `r.m` is set. The typed program
does not contain that fact. A rule keyed on the class name, the method name,
or the printed text would also accept user code that has the same shape and no
such guarantee. The fixture has that user code as a negative control, and it
must stay rejected.

The overlay makes each method test the value that it uses:

```diff
 // matchedLeft and matchedRight
-if (r.m == null)
+if (r.m == null || r.s == null)
   throw "No string matched";

 // matchSub, pattern without the g flag
-if (b) {
+if (b && r.m != null) {
   r.s = s;
   r.m.index += pos;
 }
```

These are ordinary runtime tests. TypeScript narrows `this.r.m` and
`this.r.s` from them, and the generated class has no `!` and no new cast:

```ts
const b_1: boolean = this.match(/* ... */);
if (b_1 && this.r.m != null) {
  this.r.s = s;
  this.r.m.index += pos;
};
return b_1;
```

### What changes in classic JavaScript

Classic JavaScript gets the same three conditions. It is not byte-for-byte
equal to the Haxe 4.3.7 output, unlike the `Bytes` overlay. The behavior is
equal for every search that the `EReg` contract specifies:

- `match` stores `m` and `s` together, and `matchSub` stores `s` when it stores
  a match. After a completed search, `m != null` therefore means that `s` is a
  string. The added `r.s == null` test is then always `false`.
- `match` returns `r.m != null`. In `matchSub`, `b && r.m != null` is then the
  same value as `b`.

Two cases outside that contract change, and both failed before:

- `match(null)` has an unspecified result in Haxe. JavaScript can match the
  text `"null"` and store `s = null`. `matchedLeft` then threw a `TypeError`
  from the string read; now it throws `"No string matched"`.
- A subclass can override `match` and return `true` without a stored match.
  `matchSub` then threw a `TypeError` at the position write; now it returns
  `true` and leaves the position as it is.

The gate proves the size of the difference. It changes the three conditions
of the generated classic `EReg.js` back to the Haxe 4.3.7 text and requires
the result to be byte-for-byte equal to a build from the unedited module.

### Evidence

`tests/stdlib-overrides/src/stdliboverrides/SubstringMatching.hx` calls
`matchSub` with and without the `g` flag, with and without `len`, at index 0,
and for a search that finds nothing. After each successful search it checks
`matched`, `matchedPos`, `matchedLeft`, and `matchedRight` against values that
are written by hand. After a failed search it requires `matchedPos` to throw.
Official Haxe JavaScript, classic Genes, classic Genes with the unedited
module, and Genes TypeScript must all pass.

Two negative controls stay red:

- The exact Haxe 4.3.7 `EReg`, selected in place of the overlay, must still
  give four strict TypeScript errors: TS2533 at the position write, and TS2345
  twice plus TS2532 once at the `s` reads.
- `tests/stdlib-overrides/control-src/resultguard/Main.hx` has the old
  `matchSub` construct in user code under other names. It must still give
  TS2533.

`@:dce` keeps default pruning, as for the other overlays. The fixture does not
call `EReg.split` or `EReg.escape`, and the generated TypeScript must not
contain them.

Not proved: Haxe versions other than 4.3.7, and the `^`/`$` corner cases that
the upstream `TODO` in `matchSub` names. The overlay does not change them.

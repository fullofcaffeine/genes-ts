# Compilation-server equivalence fixture

This fixture is copied into disposable project roots by
`yarn test:compiler-server`. The test sends both projects and every profile
transition through one repository-owned Haxe server, while an isolated Haxe
process builds the same request into a sibling `cold` tree.

The two projects deliberately reuse the same Haxe module and field names. Their
types, directives, runtime markers, and public surfaces differ, so a
process-persistent cache keyed only by a short name or source span becomes an
exact cold/warm tree mismatch.

The harness gives each project a private, behavior-neutral define. Haxe 4.3.7
selects its own typed-module cache by compilation signature rather than
classpath identity, so without that define Haxe can return Project A's
same-named typed tree before Genes executes Project B's generator. The define
separates only Haxe's native project caches; both projects still share the same
server process and therefore the same Genes `@:persistent` macro lifetime.

The focused owner covers:

- TypeScript, TSX, classic MJS, and classic declarations;
- repeated requests and changed output roots;
- source edits, deleted/restored modules, module directives, module functions,
  DCE/library roots, occurrence-local generic extern witnesses, exact React
  state initialization types through a transparent alias, closed enum locals
  with lowered conditional initializers and inlined callbacks, enum constructor payload domains, and import
  attributes;
- the modules that Haxe types again after a one-file edit: after a complete
  TSX or classic JSX generation, the edit of a module that nothing imports
  makes Haxe type that module only, the same as with `--no-output`
  (`probes/RetypedModulesProbe.hx` reports the list; the case edits two such
  modules in turn, because one of them can hide the defect, and then an
  imported module, whose list must also equal the `--no-output` list);
- two `Generator.use()` calls in one request: the module inventory that
  replaces `Context.getModule` still lists each declaration once
  (`probes/ModuleInventoryProbe.hx`);
- a successful build followed by structured-diagnostic and raw-value
  post-staging failures in TS and classic declaration profiles, then recovery;
- active-Genes then `genes.disable` capability isolation;
- source maps, strict TypeScript consumers, runtime transcripts, manifests,
  staging/sentinel cleanup, bounded clients, unrelated listeners, signal
  cleanup, and exact owned-process death.

The generated `.tmp` directory is disposable and intentionally ignored. Do not
turn it into checked-in expected output; the cold build is the executable
oracle for the warm build.

Each request reports its start and deadline. A completed request also reports
its exit result and elapsed time. These progress records use stderr so stdout
remains available for machine-readable compiler tools. Successful stable
compiles have a three-minute deadline under repository background scheduling
(six minutes on the advisory preview lane). Expected diagnostic requests keep
the prior 60-second stable and 120-second preview limits, and the synthetic
lifecycle timeout remains independently short.

`yarn test:compiler-server:kept-types` is a separate proof, not part of the
complete owner. It answers one question for the incremental work: when is a
typed value that a macro keeps from an earlier request still correct? It uses
the project `templates/kept-types`, `probes/KeptTypeValuesProbe.hx` and
`RetypedModulesProbe`, in two lanes: Haxe alone, and Haxe with the Genes
TypeScript generator. It compares no generated file. See
[`docs/INCREMENTAL_AFTER_TYPING.md`](../../docs/INCREMENTAL_AFTER_TYPING.md)
for the cases and the result.

`yarn test:compiler-server:after-typing` is the gate for the keep rule of the
passes after typing (`-D genes.dev_incremental`, off by default). It runs the
edit lists of project A and of `templates/kept-types`, plus one React audit
error, in a new Haxe process without the define (the cold oracle) and on four
warm servers: `plain` (no define), `measure` (stamps, records and buckets, no
skipped work), `reuse` (a pass skips each declaration whose record or bucket
the keep rule keeps) and `compare` (every pass does its full work; a kept
result that would have been wrong is reported). Each warm tree and each
diagnostic must equal cold. `--modes=reuse,compare` runs only the named warm
modes. The request report is the file `<descriptor>.after-typing.json`
beside the request descriptor; it is never in the output tree.

Two passes keep results. The React audit keeps one plain record for each
clean class (`reactAudit` in the report). `genes.ts.SignatureCache` keeps the
facts of each declaration as one bucket with typed values
(`signatureCache`). The gate cannot pass empty: in each request with no edit,
the kept records and the kept buckets must be above 0; in `reuse` the skipped
audits and captures too; for the buckets also the same-object tests, and in
`compare` the compared answers. The compare failures must be 0.

Body reads of kept classes (genes-gz0l, report format 3): `keptBodyReads`
counts the typed field bodies that the walk copied from classes that Haxe
kept. In each `reuse` request with no edit in which `SignatureCache` did no
work, it must be 0: every record and bucket is kept, so no pass reads such
a body, and `PublicSurface` reads a body only when a printer asks for it
(`PublicMember.expr`). Row "no edit with the deep type" is left out:
`Lone` gets no bucket, so `SignatureCache` captures it in each request and
reads its bodies (3). At least one request of the full gate must apply the
rule. In `measure` and
`compare` it must be above 0, so the rule cannot pass because nothing is
counted. The count sees only reads through `AfterTypingClass.body`: a read
of `PublicMember.expr` during the walk would not be counted. No code reads
it there today. Red before the change: `--lanes=project-a --modes=reuse,measure`
failed with `project-a reuse "no edit": the walk copied 480 typed bodies of
classes that Haxe kept`.

Rows of the `kept-types` list that only a complete keep rule passes, each
for the `SignatureCache` bucket:

- "E1: first use of a @:generic method": the bucket of `GenericOwner` is
  rejected for `membersChanged`. Haxe did not type the class again.
- "E2: a macro-defined type with a copied stamp": the bucket of `Clone` is
  rejected for `stampNamesOtherDeclaration`.
- "a macro-defined type with its own earlier stamp (Twin)": the build macro
  of `Twinner` defines `Twin` again with the stamp of the earlier `Twin`,
  the same member list and another field type. Only the same-object test
  rejects the bucket (`otherObject`).
- "a type nested deeper than the walk limit (Lone.deep)": the capture of
  `Lone` reaches the depth limit of the enum-abstract walk. `Lone` gets no
  bucket, and each request with reuse on captures every declaration again
  (`fullWork` in the report).

Two more lanes use `templates/kept-types` with other command-line modules:

- `explained`: `Looper` exercises Haxe's post-typing `Filters.inline_constructors`
  local scalarization on an inline constructor (`phases_all`), an object literal
  (`obj_items`), and an array literal (`lit_0` / `lit_1`) carrying `Phase`.
  `SignatureCache.onGenerateTypes` captures those post-filter locals before Haxe
  saves class state or runs DCE and appends them to the class's kept bucket, so
  cold, `plain`, `measure`, `reuse`, and `compare` all emit the same closed
  `("done" | "draft")[]` / `"done" | "draft"` annotations byte for byte with
  zero compare failures and zero explained differences (`genes-f8vc.15`).
  `KeepRuleProbe` still proves the `SignatureComparison` explained-difference
  rules directly.
- `late-facts`, case F2: the first use of `GenericOwner.make` with `Phase`
  comes in a request that fails with a type error in `Lone`. That request
  still writes a new bucket for `GenericOwner` (`membersChanged`). The
  repaired request must drop it (`uncommitted` in the report, the commit
  step of `KeptRecords`), and every tree equals cold without retyping `Holder`.
  Case F1 (`genes-f8vc.15`): an edit of `HolderUser` fixes the open types
  (`items`, `cache`, `keep`) of `Holder` from another module, and a later edit
  removes those calls again. `WarmMonomorphGuard` invalidates `Holder.hx` on
  consumer edits (and skips no-edit and unrelated edits), so every warm mode
  (`plain`, `measure`, `reuse`, `compare`) equals cold byte for byte in both
  directions while keeping no-edit requests settled (`typedAgain == 0`).

The same gate has a lane `diagnostic-order`, also for builds without the
define. Haxe ends an after-typing callback at its first `Context.error` and
still runs the next callback. The lane requires the errors of both callbacks
in Haxe's order: "@:genes.library does not accept arguments" and then
`GENES-MODULE-DIRECTIVE-ARITY-001` in the usual macro order; the directive
error and then the audit error when `Generator.use()` runs twice or after
the React install. Three single checks follow: `probes/KeepRuleProbe.hx`
(each condition of the keep rule on its own), a program with an `@:rtti`
class (the request leaves the incremental path and equals cold), and a
report file that cannot be written (one warning, never a failed build).
`KeepRuleProbe` also checks the shapes of a compare difference about a
local: only "kept none, new answer" for a first-read bucket is explained;
kept `T1` and new `T2`, a kept answer with no new answer, and a bucket that
is not a first read are failures.

Mutation check, by hand, when the keep rule changes. The gate has no
automatic step for it, because it needs a broken copy of the compiler source.
In `GenerationChangeSet.keep`, remove the rejects for `TypedAgain`,
`StampNamesOtherDeclaration` and `StampDiffers`, then run
`yarn test:compiler-server:after-typing --modes=reuse` and
`--modes=compare`. Expected: `reuse` stops at the step "a Hook call inside a
condition (audit error)" with "did not fail", because the skipped audit hid
the diagnostic; `compare` stops there with `GENES-INCREMENTAL-AUDIT-001`.
Restore the file afterwards. Removing only one of the two stamp rejects
shows nothing in a lane: the other one rejects the same records. That is
why `KeepRuleProbe` exists.

Mutation checks for the buckets, also by hand. Run each with
`--modes=reuse` and with `--modes=compare`, and restore the file afterwards.

- In `KeptBuckets.kept`, return the bucket also when the keep rule rejects
  it (`--lanes=project-a`). Expected: `reuse` stops at the first edit with
  "reuse did not put back exactly the kept buckets"; `compare` stops there
  with "SignatureCache wrote a bucket for a kept declaration, or none for a
  rejected one". The counts stop the gate before a tree differs: that edit
  changes no fact of the leaf module.
- In `GenerationChangeSet.sameObject`, return `true` without reading the
  result of the test (`--lanes=kept-types`). Expected: both modes stop at
  the step "a macro-defined type with its own earlier stamp (Twin)".
  `reuse` reports "the warm tree differs from the cold tree": the stale
  bucket gives `Twin.state` the literal type of the earlier class.
  `compare` reports `GENES-INCREMENTAL-COMPARE-001` with 2 answers.
- In `KeptRecords.beginRequest`, do not remove the pending records
  (`--lanes=late-facts`). Expected: both modes stop at "F2: the type error
  repaired". `reuse` reports "the warm tree differs from the cold tree": the
  local `list` of `GenericOwner.make_kepttypes_Phase` is `string[]`, not
  `("done" | "draft")[]`. `compare` reports `GENES-INCREMENTAL-COMPARE-001`
  with 1 answer.
- In `SignatureComparison.locals`, count every difference of a first-read
  bucket as explained (the rule before this change). Expected: the run
  stops at `KeepRuleProbe` with the case "kept T1, new T2, first read".

`--lanes=project-a,kept-types` runs only the named edit lists (lanes:
`project-a`, `kept-types`, `explained`, `late-facts`, `diagnostic-order`). Such a run
ends with `compiler-server-after-typing:partial`, not with the `ok` line of
the gate.

Run the complete stable owner with `yarn test:compiler-server`. Use
`yarn test:compiler-server:rollback` when changing exception handling,
transaction cleanup, or the Haxe preview lane: it executes only the TS/classic
post-staging failure and recovery contract.

## Macro-state checkpoint

The fixture was extended after the architecture checkpoint because the earlier
generic call used only `@:ts.explicitTypeArguments`. That path derives a type
from the current callee and never consulted the lower-level
`TypeArguments.call(...)` registry that the checkpoint had identified as
suspicious.

The reduced probe now compiles one exact call position as `String`, then `Int`,
then `String` again. Before the correction, the first stable warm request
failed because its cached carrier could not find the witness in the generator's
macro context. The fix removed that static registry: inert typed facts now live
on the exact carrier occurrence and both emitters erase them. Copied source
positions can consequently carry different facts safely, and the server does
not need a compiler-wide session or persistent typed cache.

The checkpoint classifications are:

| Owner | Executable evidence | Result |
|---|---|---|
| `ExplicitTypeArguments` | Same absolute call site with String → Int → String, plus two copied occurrences at one source span | **Defect reproduced and fixed.** Facts are occurrence-local in the typed tree; no mutable macro registry remains. |
| Generator callbacks and `@:genes.generate` membership | Identical repeats, edit/delete/restore, profile changes, a final return to the first tree, and `a-rtti-server` (an `@:rtti` class and a subclass after a priming request) | **No observable stale output in the TypeScript profile.** Current-generation metadata continues to select the correct module inventory. Known limit: in the classic profile, an `@:rtti` class keeps the stamp in its `__rtti` string, so warm and cold output differ for such classes. |
| `CompilerInternal.GENERATOR_ACTIVE_DEFINE` | Active Genes requests followed by `genes.disable`, then a successful request | **Request-scoped in the supported lane.** The disabled request fails at the authored carrier and publishes nothing. |
| `PublicSurface` | Application/library DCE changes and two same-named projects with different public field types | **Explicit reset is effective.** Strict consumers observe only the current project's surface. |
| `SignatureCache` | Same-named projects with String versus Int fields and generic arguments | **Explicit reset is effective.** Generated implementation and classic declarations equal isolated cold builds. |
| `JsxContext.intrinsicContracts` (genes-gz0l) | `a-intrinsic-provider-edit`: `IntrinsicCompA` and `IntrinsicCompB` use one custom intrinsic tag; after one request, the provider changes the callback payload from `PingA` to `PingB` | **Defect reproduced and fixed.** Before the genes-gz0l fix, only the first module that looked the tag up called `Context.getType` for the provider, so the server kept `IntrinsicCompB` and its callback kept `PingA` (warm differed from cold). A shared answer now asks Haxe for each recorded provider path again, so every module depends on the provider. Warm equals cold, and both modules name `PingB` only. |
| `ModuleDirectivePlan` | Edited/restored directives and distinct same-named project prologues | **Explicit reset is effective.** Directive spelling/order follows the current request. |
| `TypeUtil.registerType` / `bootType` | Intrinsic-first and direct-import-first field-level `@:jsRequire` edits in `yarn test:genes-ts:source-inline-server`, plus the complete server matrix | **Defect reproduced and fixed.** The first `Generator.use()` in every request refreshes that compilation's declarations; both edit orders restore byte-identical trees on Haxe 4.3.7. Haxe 5 preview still exposes the separate advisory DCE variance described below. |
| Generator output path and sentinel fields | Changed roots, TS/classic extensions, staged failure/recovery, manifest and sentinel checks | **Current request wins.** Prior owners remain intact and private debris is removed. |
| Raw generation throws | TS and classic declaration builds throw a plain Haxe string after every emitter has staged its files, in cold and warm processes | **Wrapped by the supported Haxe macro runtime.** The same `haxe.Exception` rollback boundary preserves the prior tree and removes the stage/sentinel before a corrected request. |

On Haxe `5.0.0-preview.1`, exact preview output still fails before the longer
matrix: after the compiler's casting stage, cold and warm `genes.Register` are
equivalent, but after DCE the generic `js.lib.Object.defineProperty` monomorph
is unresolved in the cold tree and resolved to `{}` in the warm tree. Genes
therefore prints the warm request's checked `unsafeCast<{}>` and the cold
request prints the direct value. This is a visible preview typed-AST variance,
not a TypeUtil owner mismatch or a relaxed file allowlist. Preview remains
advisory; stable Haxe 4.3.7 remains the blocking lifecycle contract.

`yarn test:compiler-server:rollback` isolates the publication boundary from
that known variance. On preview it compares the corrected cold build with its
own cold baseline and the corrected warm build with its own warm baseline; it
does not pretend those two different typed trees are byte-identical. Stable
Haxe continues to require cold/warm identity in both the focused rollback probe
and the complete server matrix.

## Incremental-generation shadow and replay gates

`yarn test:compiler-server:shadow` runs `scripts/test-compiler-server-shadow.ts`.
It is its own local gate (routing id `compiler-server-shadow`, with no hosted
job); `yarn test:compiler-server` no longer runs it. It
copies `templates/incremental` and applies a fixed list of about 80 scripted
edits: bodies of modules with no, few and many importers, signature and
inline constant changes, the first and last use of a method that dead-code
elimination removes (also of a method with an override in a subclass in a
third module) and of a type used only in type positions, a property whose
setter dead-code elimination removes, the first use of a `@:generic` method,
inference through a third module, a typedef chain, generic instances, types
that a build macro and an expression macro load, import cycles, `@:expose`,
module directives, HXX markup, a props type named by a string in metadata, a
dynamic iterator, the first use of `js.Lib.global` and of `js.Boot.isEnum`
(feature answers that change the output of unedited modules), a late member
of a module that is never clean that closes an import cycle (`inc.CyHub`,
`inc.CyBase`, `inc.CyChild`), another module that extends the generic
structure `inc.Env.Envelope` and so writes the signature fact of its field
(both directions), a macro of another module and an after-typing macro
(`inc.MetaMacro`, `inc.MarkMacro`) that add `@:ts.returnType` to a field of
`inc.MetaTarget`, which Haxe does not type again, and a value of the enum
abstract `inc.Color` that the copy in `inc.ColorFacts` spells (`inc.ColorFacts`
must be dirty; before genes-f8vc.14.31 the generic `inc.Env.Bag` spelled the
values too, and only rule 7, the witness, made `inc.Env` dirty), private types
with one name, enum abstract values, new, edited, deleted and renamed
declarations, type errors, a generation diagnostic, a failure in
`onGenerate` and one after the commit (`inc.FailMacro` and flag files), a
define change, a failure after typing, a changed resource file with no Haxe
source edit, an `@:rtti` class, a new top-level name, a macro that gives a
new class the stamp of the old one (`inc.CloneMacro`), output folders beside
the old one and at another depth, a candidate folder whose sibling holds a
source folder, descriptors that ask for compare or reuse without
afterTyping reuse and for measure with afterTyping measure, and an edit of a
Genes source file. The init macros `inc.LateMacro` and `inc.CloneMacro`
define the classes `inc.Late` and `inc.Clone` after typing in every request;
the gate requires that they are emitted and never clean.

The edit list runs twice (`--modes=compare,reuse`, the default), each time in
a new copy of the template and on new servers. After each edit the same TSX
request (with source maps) runs three times:

- in a new Haxe process: the cold oracle;
- on a warm server without `-D genes.dev_incremental`: **G0**, the warm tree
  equals the cold tree with no cache, and **G2**, `probes/EpochStampProbe.hx`
  finds no epoch stamp;
- on a second warm server with the define and a request descriptor with
  `"afterTyping": "reuse"` and `"generation": "compare"` or `"reuse"`:
  **G1**, the published tree equals the cold tree and the request reports
  the cold build's warnings. With `"compare"`, the report beside the
  descriptor (`<descriptor>.report.json`) also lists 0 mismatches for the
  modules that `"reuse"` would replay: files, warnings, final member list,
  root flags, recorded answers, added features and public entries. With
  `"reuse"`, those modules are not printed; their stored output is staged.
Each log starts with the tested commit (`git rev-parse HEAD`) and
`git status --short`.

For a request with no edit, every emitted module except the root module,
`inc.Late`, `inc.Clone`, `inc.CyHub` (it asks for a feature that emission
adds) and modules that used Haxe's printer must be
replayed (reuse) or replayable (compare), and the checks before emission must
not fall back. The gate prints the replayed modules of each edit and fails
when the reuse pass replayed none.

A replayed module is not printed, so its own stages read none of its typed
bodies (genes-wcd0). The report counts the bodies that Genes read for the
replayed modules outside the replay audit (`replayedBodyReads`, report
format 6). The count does not depend on host speed. One read stays eager and
is not counted: the constructor body in `Module.fieldsOf` (it gives the
field its type and position). The bodies of overload signatures were also
eager until genes-gz0l; `PublicMember.expr` now reads them on first use, and
such a read is not counted either (the review of genes-ts #263 measured 21
eager reads of both kinds in the `no edit` row).

The gate requires 0 on every request. That holds only because no fixture
has a dirty module that calls `resolveModuleFunction` on a clean module.
Such a call correctly reads the bodies of the clean module's functions for
a shape check; a one-component edit of Caffeine reports 42 for that reason.

Stage 3, slice S3 (`genes-f8vc.9.20`) avoids constructing `Module` values
for clean modules during inventory in a pass with stored edges. Each
`CachedModule` stores plain-data initial inventory facts (`CachedInitialModule`:
initial members, member names, `context.concrete` typedef checks, root/emit
flags, public module-function candidate flag) and its `reactRefreshComponents`
split list. In `storedPass`, clean modules whose concrete-type checks still
hold stay unbuilt in the generator's module table and materialize lazily only
when a reachability step adds a late member, a dirty module calls
`Module.resolveModuleFunction` on that owner, or the rolling replay audit
prints it again. Import-cycle queries (`Module.reachesAtRuntime`) and React
Fast Refresh split queries read stored plain data without building the clean
`Module`. The report records `skippedCleanModules` and `replayedModulesBuilt`
(report format 7); on settled requests the gate checks `skippedCleanModules > 0`
and exact conservation `skippedCleanModules + replayedModulesBuilt == replayed`,
and the `S3` edits exercise lazy owner materialization for a dirty importer
calling a clean `@:genes.moduleFunction` owner (where `allowReplayedBodyReads`
permits the clean owner's shape check).

Before this rule, the inventory read every field body of every module when
it made the `Module` values. The `no edit` row counted 166 reads for its 106
replayed modules; that count includes `ClassField.expr()` calls for fields
that have no body. A one-component edit of Caffeine spent about 3 of its 4 s
of inventory time on clean modules.

`--only=<a|b>` runs the first request and
the edits whose id contains `a` or `b` (`=a` for an exact id; plain text,
never a regular expression); `--skip-plain` skips the server without the define.
Such runs end with `compiler-server-shadow:partial`.

Before the edits, `probes/CleanRuleProbe.hx` checks the rules that must hold
before stored output may be replayed, each case with made-up inputs:

1. The session key holds no absolute output path, only the way from the
   output folder to the project root and the output file name
   (`GenerationChangeSet.outputKeyLines`). A development session writes each
   build to a new candidate folder; a sibling folder keeps the lines, a
   folder at another depth or another extension changes them. The edits
   "output in a sibling folder" (result `incremental`, nothing typed again)
   and "output in a folder at another depth" (result `full`, "the session
   key changed") show the same on a real server.
2. A module whose epoch list is empty (the after-typing callback saw no
   declaration of it, so no stamp says that Haxe kept it) is never clean,
   also when the stored list is empty too; a module that read it by name is
   not clean either. Haxe 4.3.7 gives every declaration to the after-typing
   callback, also one that a macro defines there (`inc.Late` above), so only
   the probe reaches an empty list.
3. `"generation": "compare"` and `"reuse"` need `"afterTyping": "reuse"`.
   Otherwise the request is refused: the report has the result `off`, the
   refusal code `compare-needs-after-typing-reuse` or
   `reuse-needs-after-typing-reuse` and its reason, the generation cache is
   neither read nor written, and the tree is published in full.
4. The rules of slice S1 (the items of the review of #243): a failed
   same-object test falls back, and a module is clean only when each of its
   declarations has the same same-object proof as when its output was
   printed (item 1); a module with no stamp falls back when it is still in
   the generator list with a changed fingerprint, and is only dirty when it
   left the program (item 3); a module whose stored map names a source inside
   a folder where the stored and the current output paths part is dirty
   (item 4); a module without an output file is in rule 6 too (item 6); a
   module that asked for a feature that emission can add is never clean; and
   compare and reuse do not use a cache that afterTyping `"measure"` wrote
   (item 7).
5. Metadata with its arguments is part of the fingerprint, as a set
   (review of #244, round 2): a new entry or argument on a class, a static
   field, an enum, an enum constructor, an abstract or a typedef changes it;
   a duplicate entry or an excluded name does not. No Genes source outside
   `genes.incremental` reads an excluded name, except `Generator.needsGen`
   for `:genes.generate` on the classic path. Every literal
   `addFeature("...")` of the Genes sources is in `EMISSION_FEATURES`.
   The same holds for a field of an extern-only module and for a field of
   an anonymous structure, in a typedef body or in the type of a class
   field (genes-f8vc.9.24, L1 and L2 of the round-3 review of #244), and
   for a field of an anonymous structure in a type-parameter constraint of a
   method, a class, a typedef, an abstract, an enum or an enum constructor,
   also a constraint that names its own parameter (genes-f8vc.9.26, L5 of
   the review of #245), and for metadata on a type parameter itself (M1 of
   the review of #246). Both hold for the type parameters that a field of
   an anonymous structure declares, as in `{function pick<T>(item: T): T;}`
   (M3 of the cross-model review of #246). Type parameters that only a
   typed body declares, such as those of a local function, are not in a
   fingerprint; item 6 covers them. The final member list (`ModuleFingerprint.members`)
   holds the same text for a member that the walk adds late: the metadata
   of the declaration and of its constructors, and of the anonymous
   structures in its types and constraints (L6). A member in the
   generator's list leaves that text out, because its fingerprint holds it.
6. Body metadata (genes-f8vc.9.27, S3 of the review of #246). The macro
   API of the running Haxe has exactly four kinds of metadata holder
   (`ClassField`, `EnumField`, `BaseType`, `TVar`) and one more writer
   after typing (`BaseType.exclude()`); each has a check (see "Body
   metadata" in `docs/INCREMENTAL_AFTER_TYPING.md`), and a Haxe version
   with another one fails here. No Genes source reads `TVar.extra` (the
   type parameters of a local function) except
   `SignatureCache.localTypeParameters`, which records their metadata for
   the replay. The readers of a local variable's own metadata, which the
   replay cannot ask again, are the listed ones; a new reader fails the
   probe. `ModuleFingerprint.holdsStructure` finds a structure in
   `Null<{...}>` and in a function result, and none in `Array<Int>`. A
   module that recorded an answer that no later request can ask again
   (`GenerationCache.UNKNOWN_ANSWER`) is dirty (rule 11), and the request
   still applies the rules to every other module. Only this probe case
   covers rule 11; no gate row reaches it end to end. Its only known
   trigger was a local generic function in a class initializer, and
   keeping the holders of class initializers (review of genes-ts #258)
   removed it.

Two inputs of a module's output are not visible in Haxe's typing, and the
gate covers both. The request embeds one resource (`-resource`), and the
module `haxe.Resource` prints its bytes: after the resource edit the session
key must differ, so the result is `full`, not `incremental` with stale
bytes. The module `inc.Legacy` holds one `__js__` call, and Genes reports
"__js__ is deprecated" when it prints the call: every request, cold and
warm, must report the same warnings, also when `inc.Legacy` is replayed
(the replay reports its stored warnings), and the shadow report must count
them (`printWarnings`).

The generator and the passes after typing (previous section) use one request
owner. `IncrementalRequest` decides the mode, and `GenerationChangeSet` adds
the stamps, records the same-object proofs and builds the session key once
after typing; the shadow only reads them. A descriptor without `generation`
runs no shadow and writes no shadow report. `"generation": "measure"`
applies the clean rules, stores the files and reports the clean share
without comparing or replaying.

Stage 3, slice S2 (stored edges). A request with a usable cache does not
build the dependency plan of a clean module during the reachability walk.
Each live visit of a module records its steps, keyed by the module's member
list when the visit starts; a clean module takes the steps recorded for its
member list now, and answers import-cycle questions from its stored runtime
requests. The walk with stored edges leaves the recorded path when the record
has no visit with that member list, when a stored step adds a declaration
whose stamp changed, when the declaration of a stored step has other
target facts than the recording request saw (`checkStoredTarget`), or when
a check before emission fails. The live walk reads a target only through
`WalkTarget.inputsOf`, and the step records the text of its result
(`WalkTarget.inputsText`): the kind, the extern flag, the module and the
name, which the walk reads before it takes a step, and the metadata, which
the plan reads. A fact that the walk starts to read is a field of that
result, so the record holds it too. An after-typing macro can change two of
these facts without a new stamp: the metadata (it can add `@:ts.type`) and
the extern flag (it can call `exclude()`, and the walk takes no step to an
extern declaration). Then the request
runs again from the inventory with live edges and no clean module, before any
`api.addFeature`. The report's `walk` object says what happened (`verdict`:
`none`, `on-path`, `left` or `drift`; `drift` always fails the gate).
`--modes=measure` walks live only and reports how often the stored walk would
leave the recorded path (the go/no-go line `walk with stored edges: X of Y`);
in compare, the stored walk and the live walk run in one request and any
difference of their results is a mismatch. The edits whose ids start with
`S2` cover the order-sensitive cases:

- a type-only use (through a typedef field: a local variable type makes
  dead-code elimination keep the class) of a class that dead-code
  elimination removed (`inc.Den.DenNote`), in a module that stays clean,
  first and last; with no edit between them `inc.Den` has two recorded
  member lists, and only the visit with `DenNote` creates `inc.DenDeep`, its
  superclass;
- two sources (`inc.PairWayA`, `inc.PairWayB`) that add late members to one
  clean module (`inc.Pair`), with their visit order flipped and back;
- a typedef (`inc.Tinted.TintAlias`) whose class `inc.Tint` becomes concrete
  and stops being concrete (since genes-ts #249, the request where it
  becomes concrete generates in full, because `inc.Tint` moves from the
  unlisted part of its fingerprint to the listed part);
- the import cycle through a third module (`inc.CyHub` rows) with no edit,
  so that clean modules answer the cycle question from stored requests;
- a module that only the walk creates (`inc.Ghost`), made by a stored step
  of the clean typedef module `inc.GhostHint`;
- an import alias on every request (genes-44h0): `inc.AliasModel` imports
  `inc.AliasShape as AliasedShape`, and `inc.AliasUser` reads a field of
  that type, so its walk takes a step to the alias. Haxe 4.3.7 makes the
  alias a private typedef of `inc.AliasModel` that is in no declaration
  list, so the inventory did not know it: every request left the recorded
  path, and a session that names a type through an alias never replayed a
  module. `TypedModuleInventory.importAlias` finds it now, and its stamp is
  a digest of the epochs of `inc.AliasModel`; the `no edit` row fails
  without it. The `ALIAS` rows then edit the alias target while the
  importer stays untouched, point the alias at `inc.AliasShapeTwin` (same
  shape) and back, do the same for the alias that `inc/aliashx/import.hx`
  gives `inc.aliashx.AliasHxModel`, and make `inc.AliasUser` stop naming
  `AliasedShape` and name it again; after each change a request with no
  edit must replay and stay on the recorded path. The last rows cover
  DCE-removed inline helpers (genes-cil5): only `inc.AliasInline.make`
  (return type) and `inc.AliasInline.bodyOnly` (body local) name their
  aliases `InlinePt` and `InlineBodyPt`, dead-code elimination removes both
  helpers while keeping the class for `label`, and the inferred return type
  of `inc.AliasUser.made` still names `InlinePt`. `SignatureCache` captures
  these module-owned typedef references before DCE inside its `KeptBuckets`
  bucket, so warm no-edit requests stay `on-path` and replay clean modules,
  including after retargeting `InlinePt` to `inc.AliasShapeTwin` and back,
  and when `inc.AliasInlinePeer` imports `inc.AliasShape` under the same
  alias name (`InlinePt`) and is visited before `inc.AliasInline`'s own
  `InlinePt`;
- declarations of an unchanged module in another order (genes-zt9w, the
  `ORDER` rows): Haxe 4.3.7 builds its generator list by module path, but
  adds the parent class, the interfaces and the types that a static
  initializer reaches before a class. A static initializer of `inc.OrderA`
  moves a declaration of a module that Haxe does not type again:
  - the interface `inc.OrderM` moves before the extern class
    `inc.OrderM.OrderMNative`. An extern class is never printed, so the
    output is the same and the request must replay. Before genes-zt9w the
    fingerprint held every declaration in list order, and the request
    generated in full. In Caffeine the same kind of move
    (`haxe.Constraints.IMap` before its abstracts on the first warm request
    after a cold build) made one full generation of 79 to 96 s;
  - `inc.OrderPair.OrderPairB` moves before `OrderPairA`. The printed order
    changes, so the request must generate in full.
    (Two printed declarations of one module with the same emitted name are now
    rejected with `GENES-DUPLICATE-EMITTED-NAME-001` instead of silently
    dropping the second declaration, genes-802d.)

  So the fingerprint sorts only the declarations that can never be members
  (abstracts, extern classes and extern enums) and keeps the list order of
  the others. `CleanRuleProbe` checks the same rule with both orders of
  `haxe.Constraints` and `inc.OrderPair`;
- the rows of the review of slice S2 (ids start with `RV6`, modules
  `inc.Rv*`): one late member that two clean typedef modules name, two late
  members of one clean module whose order follows the visit order, a late
  member of a clean module that closes an import cycle through two clean
  modules, a generic instance named in a type position and then used at
  run time, and a late member that is renamed;
- after-typing metadata on a walk target with the same member list and
  stamps: `@:ts.type` on the late class `inc.LateEnum.LateBox` removes the
  edge from the clean module `inc.LateUser`; the stored step records the
  target's metadata, so the walk would leave the recorded path there, but
  since genes-ts #249 the metadata comparison before the passes after
  typing makes the request generate in full first; on the listed class
  `inc.ListedTs.ListedBox` the fingerprint of its module makes the request
  generate in full before any walk;
- the opposite case: an after-typing macro removes `@:ts.type` from the
  late class `inc.LateEnum.LateTyped`, which no stored step names, so the
  clean module `inc.LateUser` gains an edge that its stored steps lack. The
  metadata checks of genes-ts #249 (`GenerationChangeSet.compareMetadata`
  and `ModuleFingerprint.unlisted`) make the request generate in full;
- an after-typing macro calls `exclude()` on an enum of `inc.ExclOwner`
  (`inc.ExcludeMacro`), once before and once after the after-typing passes
  of Genes. The enum becomes extern with no new stamp and no metadata
  change, so the walk takes no step to it from the clean module
  `inc.ExclHintUser`, which names it only in a typedef field. The class
  comes first in `inc.ExclOwner`, and the walk visits `inc.ExclHintUser`
  first, so the member list of the visit of `inc.ExclOwner` still matches
  the record. Only the extern flag in the target facts that
  `checkStoredTarget` compares leaves the recorded path; without it,
  compare reported drift and reuse published a stale tree (must fix of the
  review of genes-ts #247). Since genes-rhz0, post-DCE `ModuleFingerprint.addEnum`
  (`of` and `unlisted`) records `enm.isExtern`, so rule 6 catches both early
  and late excludes (`inc.ExclOwner`, `inc.ExclTail`, and the lone-module enums
  `inc.ExclAlone` and `inc.ExclAloneLate`) before any walk, keeping `compare`
  and `reuse` equal to cold even when an excluded enum is alone in its module
  and its importer names it only in a typedef field (`inc.ExclHintAlone`);
  `checkStoredTarget` remains as defense-in-depth (directly unit-tested in
  `CleanRuleProbe.checkStepInputs`);
- metadata that only a typed body holds (S3 of the review of #246;
  genes-f8vc.9.27): `inc.BodyMetaMacro` writes `@:ts.type("string")` on
  the field of the structure in the constraint of the type parameter of a
  local function of `inc.BodyMeta`, on the type parameter of another local
  function, on the field of the structure in the declared type of a local
  variable, and on the field of the structure in the type of an argument of
  a local function. Haxe does not type `inc.BodyMeta` again, and no
  fingerprint holds these holders. Each row was red on genes-ts eee0d60d in
  reuse (`inc/BodyMeta.tsx` differs from cold); now the recorded answer
  (`bodyParams` or `bodyType`) that `inc.BodyMeta` asked differs, and the
  request generates in full. The request after them replays every clean
  module. Two more rows do the same in class initializers (review of
  genes-ts #258): a structure in a local's type in the initializer of
  `inc.BodyInit`, which reuse replayed stale on genes-ts 56c55b16, and a
  structure in the constraint of a local generic function in the
  initializer of `inc.BodyInitGeneric`, whose missing holder made every
  request with a cache generate in full there;
- an HXX error in the only dirty module (`FB3`: an unknown attribute on an
  intrinsic element; `FB4`: an unknown prop of a component), so that the
  error comes inside a request whose walk takes stored edges: the shadow
  and plain warm requests must print exactly the errors of the cold build
  (`sameErrors`), and the repaired request stays on the recorded path;
- `-D genes.extern_init_warning` on, with an edit that leaves the recorded
  path: Genes warns about each extern class with `__init__` (Haxe's `Math`
  and `String`, and `inc.RvExtInit`) while it reads the type list, and the
  request that generates a second time must still report each warning once.
  Every request compares these generator warnings with the cold build.

The script prints, but does not judge, the clean share, projected generation
time, shadow overhead and cache size of each edit. Times are diagnostic
unless the 1-minute load stays at 2.0 or less.

### Rolling replay audit and cold build (genes-f8vc.9.23)

The clean rules are the first net under reuse, and reviews have found holes
in them more than once. Two runtime checks compare bytes, so they also see a
stale result that no rule reads.

The **rolling replay audit** runs in Genes. After a `"generation": "reuse"`
request has committed its tree, and before the request returns, Genes prints
`audit.modules` of the modules
that it replayed (descriptor field `audit`, default `{"modules": 2, "seed":
0}`) once more into a scratch transaction (`OutputTransaction.scratch`, memory
only) and compares files, maps, print warnings, added features and public
entries with the stored entry (`IncrementalShadow.auditModule`). The module
that waited longest since its last audit goes first; equal waits follow a
digest of the seed and the name (`ReplayAudit.choose`; `yarn test` runs
`tests.replayaudit.ReplayAuditProbe` on the order, the seed and the
descriptor field). A difference warns `[GENES-INCREMENTAL-AUDIT-001]`, is
listed in the `audit` part of the report (format 5), and drops the generation
cache: the stale entry is evicted, and the next request generates in full.
The audit ages stay when the cache is dropped, so the rotation goes on where
it was. Before this check, a replayed module kept its stored entry, so a
stale module stayed stale until Haxe typed it again.

What the audit cannot see: the new print uses the facts of the same request,
so a stale fact that the request itself took from the cache is in both
prints: a member list or module set of the walk with stored edges, a stored
runtime request list, a kept fact of the passes after typing, the Haxe cache.
With `checkStoredTarget` switched off, the row "after-typing macro makes an
enum extern after the Genes passes" publishes stale `inc/ExclHintUser.tsx`
and `inc/ExclOwner.tsx`, and `--audit=all` reports only `inc.ExclHintUser`
(review of genes-ts #259). Only the session's cold build sees that class.

The shadow gate runs the reuse pass with `--audit=all` by default: every
replayed module is printed again in every request, so the pass also proves
that the audit reports no difference on any edit of the list (no false
mismatch). `--audit=<n>` and `--audit=off` change the count (a partial run).
The rows whose ids start with `L3` reach limit L3 of the round-3 review of
genes-ts #244, metadata that only a typed body holds: `inc.ArgMetaMacro`
writes `@:ts.type("string")` on the local variable of the argument `count`
of `inc.ArgMeta.show` from an after-typing callback, and later removes it.
Haxe does not type `inc.ArgMeta` again and no clean rule reads that metadata.
Compare must report `inc.ArgMeta` (the hole is real); in reuse the tree may
differ from cold only in `inc/ArgMeta.tsx` and its map, the audit must report
the module, drop the cache and warn, and the next request must generate in
full and equal the cold tree.

Red, then green (`--modes=reuse --only=L3 --skip-plain --skip-probe`): with
`--audit=off` the gate fails at "L3 no edit after the audit dropped the
cache": that request publishes `inc/ArgMeta.tsx` and its map, which differ
from cold, because the stale entry stayed in the cache. With the audit on,
the same rows pass.

The **cold build** runs in the development session
(`GenerationReuseOptions.coldCheckEvery` in `tooling/README.md`): after every
Nth accepted warm generation, while no edit waits, the session builds the
accepted revision in a new Haxe process without the incremental define and
compares that Genes tree with the published one. `tooling/src/session-test.ts`
checks with a fake compiler the schedule and idle delay, the cancel by an
edit, also by an edit that only a reconciliation finds, the repair after a
difference and its check, the repair stop after a second difference, a cold
failure, and a candidate with an audit difference that is never published; `tooling/src/session-warm-server-test.ts` runs a reuse
session with real Haxe on project A, where the audit prints every replayed
module and both cold builds must equal the published tree.

Cost (fixture, diagnostic: shared machine, 1-minute load 8 to 12). With the
default `audit.modules` 2, the audit took a median of 6.3 ms per request
(mean 15.1 ms, largest 101 ms) over 37 no-edit requests that each replayed 99
modules (`--modes=reuse "--only=no edit" --skip-plain --skip-probe
--audit=2`, the `audit.ms` of each report). Auditing all 98 replayed modules
took about 600 ms per request, about 6 ms per module. The audit runs after
Genes commits, but before the request returns; a development session
publishes after the request, so there the audit time is on the publication
path. Whole request times of runs with and without the audit differed by more than the
audit itself under this load, so they are not a measure of it.

## Module requests (G3)

`yarn test:compiler-server:module` uses the project `templates/module-request`
and one warm server. A full request (`--main mr.Main`) with
`"moduleRecords": true` stores the records of `genes.incremental.ModuleRequest`.
After each scripted edit, a module request names the edited module as the only
root (no `--main`) and writes into its own sibling folder. The gate requires:

- the expected result for each edit: `preview`, or a refusal code such as
  `uses-changed` (the only call of a private helper was removed: an edit
  beyond literal values changes the module's use skeleton) or
  `public-shape-changed` (an inline constant changed, so importing modules
  print another value);
- for a preview, only the module's files in the folder, each byte-identical to
  the same file of a cold build of the edited program; for a refusal, no
  module file in the folder (an earlier preview there is retired);
- after each module request, a full request whose tree equals the cold tree, so
  a module request leaves nothing behind in Haxe's cache;
- records that match the sources (genes-f8vc.14.8). Every descriptor asks
  for the records text (`"recordsText": true`), so each full request and each
  module request writes the stored records as plain text beside the
  descriptor (`<descriptor>.records.txt`, `ModuleRequest.recordsText`). After
  an accepted preview the report says `records: "advanced"`, and the text
  must equal the text that the full request after it writes for the same
  sources; that full request must also find the advanced records equal to
  its own (`advancedCheck: "equal"` in its records report). After a refusal
  the report says `records: "kept"`, and the text must equal the text of the
  request before it: a refused preview leaves no advanced record. A request
  refused with `no-records` runs in a macro state that holds no records (a
  new server, or Haxe typed the macro classes of Genes again), so its text
  must show none. A full request never finds advanced records that differ from its own
  (`advancedCheck` never starts with `differs`). A preview of the module of
  the `--main` class keeps the records (`records: "kept: ..."`): a full
  request marks its `main` function `@:keep`, which a module request cannot
  see.

The tree check of a preview compares cold with the tree that a session
shows before the edit: the last full tree and every preview accepted since,
that is the cold tree of the last accepted preview. A refused step shows
nothing and leaves that tree as it is.

After the base list, each review scenario of PR #250 runs as its own group
(its own server and copy, with extra source files): types and `Std.string`
that keep a declaration (s02, s03b, s08), edits outside the module's imports
(s05, s12, s14), a feature that only the edited module defined (s10), field
types that another module's use decides (s09), a request that fails after
Genes added its roots (s18), descriptors written for another request (S2,
s14), a stale preview folder (s19), a use that is alive only through the
edited module (r01), a field type that makes another module's class used
(r02), an `@:ifFeature` field (r03) and the deleted files of the mark for a
new typing (r05).

The `chain-` groups make previews in a row without a full request between
them (genes-f8vc.14.8). Before, the second preview of such a row was
compared with the records of the last full request and refused. The base
list has one such row: a preview of `mr.Theme`, then a preview of
`mr.Button`, which imports it (before: `other-modules-typed`).

- `chain-importer` makes the same two previews from a new server.
- `chain-unrelated-and-transitive`: a preview of `mr.Leaf` after a preview
  of `mr.Theme` (before: `source-changed`), then a module request of
  `mr.Panel`, whose program holds the `mr.Button` of the full request. That
  `mr.Button` depends on the `mr.Theme` that the first preview replaced, so
  Haxe types it again and the request is refused (`other-modules-typed`):
  the limit of the rule.
- `chain-refused` (`-dce std`): a structural preview of `mr.Card`, a refused
  edit of it (`dce-use-added`), which must leave the records of the first
  preview, a preview of `mr.Card` checked against them, and a preview of
  `mr.CardUser`, which imports `mr.Card`.

On Genes before the change, the importer rows give `other-modules-typed` and
the unrelated row `source-changed`, and no request writes a records text.

Three more `chain-` groups come from the review of genes-ts #268; each
failed on its commit 1704dcac:

- `chain-type-only-target` (`-dce std`): a literal edit of `mr.Ext`, which
  names `haxe.ds.List` (removed by dead-code elimination) only inside a
  structure type. The full walk stores the second name of that step or not
  by the order of its walk, so the records text leaves it out (before: the
  texts differed and the full request reported `advancedCheck: differs`).
- `chain-global-build-refused`: the program of
  `kept-stale-global-build-after-genes` (a global build macro that types
  `mr.Fresh`, so Haxe loads it with the standard types before any init
  macro), with `server/invalidate`. A literal edit of `mr.Fresh`, a refused
  module request, then the full request, twice. The full request must not
  be refused (before: `GENES-MODULE-REQUEST-003` in each cycle): the mark of
  every module that a refused request typed fires at once. The second
  module request gives `no-records` on c1befe06 too, because Genes starts
  with a new macro state there.
- `chain-new-process-module-first`: a new server whose first request is a
  module request (refused, `no-records`), then the full request, which must
  not be refused (before: `GENES-MODULE-REQUEST-003`). A client sends a full
  request first in a new process.

The `std-` groups check the structural rule under `-dce std`
(genes-f8vc.14.7). Under `-dce std`, Haxe keeps every class of the project
whole, so a structural edit changes the edited module's own file, and
another file only through facts that `ModuleRequest.structuralRefusal`
names. `std-structural` adds a UI-like module `mr.Card` and the modules
that each part of the rule needs, and edits it step by step:

- previews, each byte-identical to cold, with the tree check: a literal
  edit, a new private function with a call, a first use of an unused
  function, a new use of another module of the program, a removed call, a
  call of `StringTools.trim` that `mr.Words` already makes, and an enum use;
- refusals, each with its code: the first call of `StringTools.lpad`
  (`dce-use-added`) and its removal (`dce-use-removed`); a new public
  function (`public-shape-changed`); a new import line, which moves the
  class that other modules import, whose position their source maps name
  (`position-changed`); the removal of the only import of `mr.OnlyHere`
  (`module-may-leave`: a full build drops `mr/OnlyHere.ts`); the first and
  the last reference to a typedef of `mr.Hints`, a module that nothing else
  reaches (`walk-target-added`, `walk-target-removed`); the first typed
  cast of the program, which keeps `js.Boot.__cast` (`feature-changed`); a new
  instance of the generic `mr.Box` and a call back that closes a cycle
  (`other-modules-typed`); and two edits that break a cycle (`import-cycle`): of
  `mr.Cycle`, and of `mr.CyBase`, whose subclass `mr.CyChild` prints its
  parent lazily while the cycle exists, so a full build changes
  `mr/CyChild.ts`;
- the rows of the review of #260, refused, each of which previewed a file
  that differed from cold before the fix: a private `@:op(A == B)` on the
  abstract `mr.Px` (cold changes `mr/PxUser.ts`) and a private
  `@:arrayAccess` before the public one of `mr.Row` (cold prints
  `Row.head(row, 0)` in `mr/RowUser.ts`), both `public-shape-changed`; a
  private `@:resolve` on `mr.Bag` (`public-shape-changed`; no stale case
  was found, because Haxe allows one resolve method and `@:forward` wins);
  and a new function in `mr.Deck` and a comment line above its private
  typedef, which `mr.DeckUser` imports (`position-changed`, cold changes
  `mr/DeckUser.ts.map`).

Round 2 of that review added three rows, each stale before it: a private
`label()` in `mr.Gadget`, which takes the `using` call `g.label()` of
`mr.GadgetUser` (with `@:access(mr.Gadget)`; `public-shape-changed`, because
such a class keeps its private fields visible), and a `@:keep` field of a
private extern class in `mr.Ext` that names `haxe.ds.List`, which the
module only imports (`dce-use-added`; cold adds `haxe/ds/List.ts`).
`std-shadow-error` makes the `mr.Gadget` edit on `mr.Knob`, whose user has no
`@:access`: the module types alone, but cold fails with "Cannot access
private field label", and the rule refuses it (`shadowed-extension`;
`programFails`: the cold build and the full request must fail).

Round 3 of that review (genes-zbva) added the `std-private-` groups. Each
adds a private `label()` to a class `mr.<name>` that `mr.<name>User` calls
through `using` in a way that `shadowed-extension` cannot see: the
extension is inline (Haxe copies its body, so no call is left), or the
receiver's type is a type parameter (`of<T: Gizmo>(item: T)`) or a
`@:forward` abstract (`mr.GearRef`). Where the user may access private
fields, Haxe then finds the new method before the extension, and cold
prints `item.label()`. On main 938a758b each of these rows published a
preview that differed from cold (`--observe` with `GENES_TEST_SOURCE`
prints `STALE mr/<name>User.ts`). Now each is refused
(`public-shape-changed`), and its `check` names the rule that refused it:

- `std-private-access`: `@:privateAccess` around the call, for the three
  shapes (`mr.Sprocket`, `mr.Gizmo`, `mr.Gear`). Another module with
  `@:privateAccess` or `untyped` code keeps every private field of the
  requested module visible. So the group also shows that a private method
  with a fresh name is refused there, and that a structural edit without a
  new field still previews;
- `std-private-untyped`: `untyped` around the call (`mr.Cog`);
- `std-private-allow`, a program without such code: `@:allow` on the class
  (`mr.Bolt`) and on the new method (`mr.Nut`), and `@:access` on the user
  that names a parent class (`@:access(mr.LeverBase)` for `mr.Lever`) or
  the field (`@:access(mr.Pin.label)`). Its last rows are controls. A
  private method with a fresh name in `mr.Latch` previews. A private
  `label()` there, whose user has no private access, previews although
  cold fails with "Cannot access private field label". This is limit B of
  #260: no stale file results, and the full request reports the error
  (result `preview-program-fails`).

Round 4 of the review (Fable on 3fa8782c) found more ways in which a new
private field changes another module's code, each a group of its own. On
3fa8782c the first six published a preview that differed from cold:

- `std-private-state`: Genes' own `State.set` typed the new value inside
  `@:privateAccess`, so a new private static extension in `mr.RivetTools`
  took `new Rivet().describe()`. `ReactHooksMacro.setState` now wraps the
  value in `@:noPrivateAccess`, and the row previews, equal to cold;
- `std-private-import`: `import mr.Dial.*` imports private statics too,
  and Haxe types a pattern without the access check, so a new private
  `static final label` turns the capture `case label` into a comparison;
- `std-private-structure`: a new private `label()` makes `mr.Lamp` unify
  with `typedef Peek = { private function label(): String; }`, so the call
  takes another extension, without private access in the caller;
- `std-private-init`: `@:access(mr.Knot)` on `__init__`, whose metadata
  Haxe drops;
- `std-private-macro-helper`: a project macro wraps the call in
  `@:privateAccess` from a helper that only Haxe's macro context loads;
- `std-private-macro-fields`: a project macro of another module prints the
  field names of `mr.Crate` (a serializer);
- `std-private-build-macro`: a build macro adds `@:privateAccess` code from
  such a helper;
- `std-private-untyped-var`: `untyped` in a static variable's value, which
  the rule reads only from Haxe's `:has_untyped` mark (on 3fa8782c the text
  also counted, so it was refused there too);
- `std-private-comment`: the word `untyped` in a comment no longer counts,
  so a private method with a fresh name previews (refused on 3fa8782c).

Round 3 of Fable on 58bff340 added three groups:

- `std-private-own-structure`: the structure with a private field is in
  the requested module itself (`mr.Globe` declares `GlobePeek` and its
  extension class before the class). A new private `label()` makes
  `mr.Globe` unify with it, so `mr.GlobeUser` takes the other extension.
  Stale on 58bff340, now refused: the requested module counts when it holds
  such a structure;
- `std-private-own-structure-first`: the same with the class first. The edit
  then also moves the declarations that `mr.OrbUser` imports
  (`position-changed` on 58bff340); the structure rule refuses it first;
- `std-private-init-macro`: an init macro other than Genes' own and the
  calls that only record a define, metadata or a class path
  (`--macro mr.Spy.install()`) makes every private field count, because it
  can change code without leaving metadata. This one does nothing, so the
  row previewed on 58bff340; it guards the rule;
- `std-private-init-macro-inline` (genes-f8vc.14.22): the same macro
  written as one argument, `--macro=mr.Spy.install()`. On d1f7735f Genes
  did not see it, and the private method previewed; now the module request
  is refused (`public-shape-changed`) with the same reason.

Each refused row's `check` names the module and the reason of the refusal.
`std-private-access` also has a private static extension that takes a call
inside `@:privateAccess`. Because a project macro makes every private field
visible, the two project-macro rows of `std-structural` (a new use of
`mr.Styles.css`, an edit of `mr.Built`, both `opaque-macro`) moved to
`std-macro`, whose program imports `mr.Styles`; there a new private
function of `mr.Card` is refused too. The `std-structural` program no longer
loads them.

`std-value-use` runs on its own server: `return Int;` in `mr.Words` is the
first value use of `Int`, so cold prints `var Int = { };` in `Std.ts`, and
its removal drops it again (both `feature-changed`). In `std-structural` the
typed-cast row already keeps `js.Boot.__instanceof`, which uses `Int` as a
value.

`-dce std` is Haxe's default when a build names no `-dce`, so the rule also
applies to such builds. `std-profile-full` makes the new-private-function
edit under `-dce full`,
which keeps the strict rule (`signature-changed`). On Genes before the rule
(`GENES_TEST_SOURCE`), every preview row of `std-structural` gets
`signature-changed` or `uses-changed`, and so does every row with a new
code except `public-shape-changed` and the two `other-modules-typed` rows.

The `anon-` groups (genes-f8vc.14.27) are React Fast Refresh programs
shaped like the Caffeine components that a module request refused on
2026-11-25 (`-D genes.react_refresh_modules`, with Genes' `InlineMarkup`
and `ReactDiagnosticsMacro`, as in Caffeine). When the edited component
prints an import of a component module, it asks whether Genes splits that
module. A module request builds the dependency plan of the import late to
answer, and the plan reads the anonymous-field facts (`anonTs`,
`anonSource`) of the fields of its typedefs. Before the fix those answers
were recorded for the edited module, whose stored entry never asked them,
so the request was refused (`answers-changed`). Now
`IncrementalShadow.planOf` records them for the module whose plan reads
them, and `ModuleRequest.planFactAnswers` requires that each one equals the
answer of the stored full request:

- `anon-private-typedef`: `mr.Creation` renders `mr.Timeline`, whose
  private typedef `SampleClip` has the field `scene: Int`. On ad63a932 the
  first literal edit of `mr.Creation` gave `answers-changed`. With only the
  report change, the reason lists three differences, each "full request:
  not asked": `anonTs mr/Timeline.hx:72:89` (`scene`), `:90:107` (`start`)
  and `:134:154` (`selected` of `TimelineProps`). Now it previews, equal to
  cold. The second edit
  and an edit of `mr.Timeline` preview on both. The second edit previewed
  on ad63a932 too, because its full request takes the stored walk steps
  of `mr.Timeline` and so built that plan during the print of
  `mr.Creation`. For the same reason the entry that a preview stored
  differed from the entry of the next full request before `planOf` held in
  every request;
- `anon-transitive`: `mr.Idea` renders `mr.Draft`, whose class reads
  `result.history` of the typedef `HistTransition` of `mr.Hist`; `mr.Idea`
  names nothing of `mr.Hist`. On ad63a932: `answers-changed`. With only the
  report change, the reason lists the three differences: `anonTs
  mr/Draft.hx:506:525`, `mr/Hist.hx:91:111` (`history`) and
  `mr/Hist.hx:114:134` (`label`), each "full request: not asked". Now it
  previews, equal to cold.

The plan check can only refuse. The edited module's own files depend on
the plan of an import through its own `refreshSplit` and `cycle` answers,
which are compared with the stored ones. The files of other modules are
guarded by `foreign-facts-changed`: a typedef of the edited module that
copies the fields of a typedef of another file (`{> Frame<Tone>, ...}`)
writes facts at those fields, which that file prints. Two groups from the
review of genes-ts #273 (row of Fable) check it, both under `-dce std`:

- `anon-foreign-facts`: `mr.Card` has `private typedef Unused = {>
  Frame<Tone>, extra: Int}`. Two literal edits preview. Then `Unused`
  extends `Frame2<Tone>`, and then declares `{value: Tone, extra: Int}`
  itself. Each keeps the flattened field list, so the signature stays, and
  each is refused (`foreign-facts-changed`; `answers-changed` on ad63a932);
- `anon-foreign-facts-stale`, the red row: `mr.Card` has `First = {>
  Frame<Tone>, extra: Int}` and `Second = {> Frame2<Tone>, other: Int}`,
  and no other use of `Frame`. When `First` extends `Frame2<Tone>`, a full
  build prints `mr/Frame.ts` again. On ad63a932 the module request
  previewed `mr.Card` alone (`--observe`: `STALE mr/Frame.ts
  mr/Frame.ts.map`); now it is refused (`foreign-facts-changed`). The field
  types that cold prints in `mr/Frame.ts` are the older defect
  genes-f8vc.14.31 (a typedef that extends a generic typedef of another
  module changes how that typedef prints); the row compares preview, full
  request and cold only with each other.

`anon-generic-importer` (review round 2 of #273): the edited `mr.Card`
has `typedef First<X> = {> Frame<X>, extra: Int}`, which writes no fact,
and `mr.User`, outside the module request, has `typedef Use = {>
First<Tone>, more: Int}`, so it writes the fact at `Frame.value`. A literal
edit of `mr.Card` is refused (`answers-changed`: `mr.Card` prints `First`,
whose fact only `mr.User` writes). Then `First` extends `Frame2<X>`: the
signature and the visible shape stay, and a full build types `mr.User`
again, which writes at `Frame2.value`. On ad63a932 and on 5fd3552e the
module request previewed (`STALE mr/Card.ts mr/Card.ts.map mr/Frame.ts
mr/Frame.ts.map mr/User.ts.map`); now it is refused
(`foreign-fields-changed`): the fields of other files that the module's
typedefs hold, with or without a fact, must be the stored ones
(`ModuleRecord.foreignFields`, read from the typed typedefs, so a request
whose facts came from kept buckets reads the same list).

An equal plan answer is a full build's answer when the same typedef
captures write each field in the same order. The modules of the request
are the stored ones. An importer outside the request is typed again; its
types are the same because the visible public shape of the edited module
is equal, but a capture writes at field positions, which the shape does
not hold. It writes at fields of its own typedefs, of unchanged modules and
of the edited module's typedefs that it extends: fields of the edited
module's own file, which the module's own questions compare in source
order, or fields of other files that its typedefs hold, which must be the
stored ones (`foreign-fields-changed`). The edited module writes the same
foreign facts (`foreign-facts-changed`). The order of the captures follows
Haxe's declaration list, which a module request does not prove.

An `answers-changed` reason now lists every difference (at most 40), each
with the stored answer or "not asked".

Copied fields have their own facts (genes-f8vc.14.31). The three stale
shapes above have one root cause: a field that a typedef copies from a
generic typedef (`{> Frame<Tone>, ...}`) kept the position of its
declaration, and its facts took the key of that declaration. So cold
printed `typedef Frame<T> = {value: "cold" | "warm"}`, and with two copies
the bytes depended on the order of the modules. Now
`SignatureCache.captureAnonFieldTypes` keys the facts of a copied field as
`<position>@<typedef>` (`copyKey`), and the printer and the dependency plan
of a typedef body, and a field access whose receiver has a typedef type,
first take the copy's fact, then the declaration's
(`readingTypedefBody`). A generic typedef then prints `value: T` in every
build. The groups:

- `anon-own-file-origin` (round 3 of the review of #273, row of Fable):
  `mr.Card` has `S<X> = {value: X, a: Int}`, `S2<X>`, `First<X> = {> S<X>,
  extra: Int}`, `Writer = {> S<Tone>, w: Int}` and a private `Second<X> = {>
  Frame2<X>, other: Int}`; `mr.User` has `Use = {> First<Tone>, more:
  Int}`. A literal edit previews. Then `First` extends `S2<X>`: on ad63a932
  and on 906e4b35 the module request previewed (`STALE mr/Card.ts
  mr/Card.ts.map mr/User.ts.map`), because `Writer`'s write at `S.value`
  hid the missing write of `mr.User`. With the copy keys `mr/Card.ts` equals
  cold, but cold still changes `mr/User.ts.map`: `mr.User` prints the
  copied field `First.value` with its position, which is now the one of
  `S2.value`. So the imported positions of a module (`importedPositions`,
  `position-changed`) now also hold the position of each field that its
  typedef bodies hold from its own files, by typedef and field path. A
  literal edit after it previews;
- `anon-copy-order-ab` and `anon-copy-order-ba`: `mr.ExtA` and `mr.ExtB`
  extend `Frame<T>` with `Tone` (strings) and `Mode` (integers); `ba`
  swaps the arguments. The second step records `mr/Frame.ts` of the full
  request (equal to cold) and requires `value: T` and the same bytes in both
  orders. On ad63a932 and on 906e4b35 the file printed `value: 1 | 2` in one
  order and `value: "cold" | "warm"` in the other (`--observe` prints
  `COPY-ORDER`).

The row `anon-generic-importer` changes too: its literal edit of `mr.Card`
was refused on 906e4b35 (`answers-changed`, because `mr.Card` printed
`First` with the fact that only `mr.User` wrote); now it previews, equal to
cold. The guard rows keep their bodies on their own lines, so that their
edits move no field position of the module's own file.

`anon-at-path` and `anon-at-path-dce-full` (review of genes-ts #276, row of
Fable): `kit.Kit` lies on the class path `lib@v1`, as a file under
`node_modules/@scope` or a pnpm `name@version` folder does. A fact key is
`<file>:<min>:<max>` or `<file>:<min>:<max>@<typedef>/<fieldPath>`. On dcb0fd15 three
readers split a key at its first `@`, so the literal edit of `kit.Kit` was
refused (`foreign-facts-changed`, its own fact listed as foreign), while
the same edit of `mr.Plain` under `src` previewed. Now
`SignatureCache.copyMarkIndex` splits at the `@` after the last `:` (a
typedef key and Haxe field path hold neither), and both edits preview, equal
to cold. On 906e4b35, which has no copy keys, both previewed. The third step
requires that `kit/Kit.ts` prints the values of `Mood`; the review predicted
a loss there under `-dce full`, but dcb0fd15 printed them too.

`anon-double-copy` (genes-f8vc.14.42): a typedef that copies the same field
twice (`typedef DualShape = {a: {> Slot<Tone>, x: Int}, b: {> Slot<Mode>, y:
Int}}` and `typedef MixedShape<X> = {a: {> Slot<X>, x: Int}, b: {> Slot<Tone>,
y: Int}}`) previously collided on `<position>@<typedef>`, so the second copy
overwrote the first and printed one copy's type for both (and overwrote `X` in
`MixedShape<X>.a.value`). Now `SignatureCache.copyKey` includes the dot-joined
Haxe field path inside the typedef (`<position>@<typedef>/<fieldPath>`),
`TypeEmitter` and `TypeReferenceCollector` descend with
`SignatureCache.readingAnonField`, and `TsModuleEmitter.receiverTypedef`
unwraps `Null` in alias chains (`typedef MaybeWriter = Null<Writer>`) while
`receiverAnonOwner` resolves nested field-access paths (`d.a.value`,
`d.b.value`). The row checks that `DualShape`, `MixedShape<X>`, `d.a.value`,
`d.b.value`, and `m.value` each print their own type and that a literal edit
of `mr.Dual` previews equal to cold.

The two guards `foreign-facts-changed` and `foreign-fields-changed` stay.
With the copy keys they are no longer needed by these rows: with both
guards disabled (a scratch copy of the source), the edits of
`anon-foreign-facts`, `anon-foreign-facts-stale` and
`anon-generic-importer` are refused by `answers-changed` (the module's own
questions now name its copies), and no preview is stale. The full gate has
not run without them, so they are kept.

The `roots-` groups (genes-f8vc.14.12) give the full requests roots beside
`--main`; the module requests leave them out, as the development session
does. Before the fix Genes knew only the `--main` root, so a module that
only such a root brought into the program was never counted as staying,
and every `-dce std` module request was refused with `module-may-leave`
(each preview row below got that code on 1704dcac, with `--observe` and
`GENES_TEST_SOURCE`, except the edits of a module that the request itself
types). Now the full request stores the class-name arguments and the
modules that each `include` line adds (`ProgramRoots`), and those modules
and every module that they load count as staying:

- `roots-class-name`: the class-name root `mr.extra.Format`, which imports
  `mr.extra.FormatHelp`. Literal edits of `mr.Button`, of the root and of
  the module that only the root imports, and a structural edit of the root,
  preview. When the root drops its only use of `mr.extra.FormatHelp`, the
  request is still refused (`module-may-leave`);
- `roots-include-recursive`: `include('mr.inc')`, with modules in a
  subfolder. Edits beside the include, of a module in the subfolder and of a
  module that only an included module imports preview. A new file in the
  subfolder is refused (`include-changed`, the rule below); the module
  request after the full request that built it previews. (A file that Genes
  first sees in a full request is unknown once, but the full request reads
  every included file before typing, so it proves what Haxe parsed.) The removal of that file is refused as a
  changed source of the stored program (`source-changed`). A changed
  include argument changes `programDigest` (`session-changed`);
- `roots-include-flat`: `include('mr.inc', false)`. A new file in a
  subfolder, which the include leaves out, still previews; a new file in
  the included folder is refused (`include-changed`);
- `roots-include-before-genes`: the same include given before
  `--macro genes.Generator.use()`. Haxe runs the file walk of `include`
  after every init macro, so the order changes nothing;
- `roots-include-dce-full`: an include under `-dce full`. A new `@:keep`
  class in the included folder calls the private `mr.Button.unused()`, so
  cold keeps that function. On 1704dcac the module request did not see the
  new file and published a `mr/Button.ts` without it (`STALE`); now it is
  refused (`include-changed`);
- `roots-caffeine-shaped`: a program shaped like Caffeine's development
  build: `--main mr.Main`, four non-recursive includes (`app.domain`,
  `app.domain.viewport`, `app.ui.viewport`, and `canvas` on the relative
  second class path `lib`) and `-dce std`. Literal edits of a module of
  `--main`, of a module that included modules import, of included modules
  on both class paths, and a structural edit of an included module, all
  preview.

The review of #269 added these groups:

- `roots-inline-define-dce-full` and `roots-inline-macro-dce-full`: Haxe
  also takes an option and its value as one argument with `=`. With
  `-D=probe_inline` before `--macro include('mr.inc', false)`, or with
  `--macro=include('mr.inc',false)`, 0723e4e8 missed the include line, and
  the `-dce full` edit of `roots-include-dce-full` published a stale
  `mr/Button.ts`. Now `HaxeArguments.read` reads both forms, and the edit is
  refused (`include-changed`);
- `roots-inline-define-class-name`: `-D=probe_inline` before a class-name
  root (`module-may-leave` on 0723e4e8, now a preview);
- `probe-macro-only-module`: an included file that is all `#if macro` has
  no declaration in the program. On 0723e4e8 it made the roots unknown
  (`include-changed`); now the literal edit previews, and the request is
  refused when the file gets a declaration;
- `probe-late-macro-only-module` (review round 2, `noInvalidate`,
  `-dce full`): `mr/inc/Late.hx` is all inside `#if macro`, with a `@:keep`
  class that calls `mr.Button.unused()`. A save in the same second turns
  `#if macro` into `#if !acro`. The module request is refused
  (`include-changed`); on d8b4b5ad the full request after it kept Haxe's old
  parse of the file and differed from cold (`mr/Button.ts`,
  `mr/inc/Late.ts`), and the next preview was stale. Now the full request
  makes Haxe parse again every included file whose content Genes has not
  proven, so it equals cold and the next edit previews;
- `roots-include-ignore-wildcard` (`['mr.inc.sub*']`: a new file in the
  ignored folder previews, one in the included folder is refused) and
  `roots-include-class-paths` (`classPaths` given);
- `roots-include-wrong-argument` (`include('mr.inc', ['x'])`, where Haxe
  skips the optional `Bool` and takes `['x']` as `ignore`): Genes reads each
  argument only in its place, so it cannot know the modules, and every
  module request is refused (`include-changed`). Haxe 4.3.7 takes only
  constant arguments in an init macro (`include('mr' + '.inc')` fails with
  "Argument should be a constant") and rejects `#if` around it ("Invalid
  macro call"), so no row has such a line.

The include rule (`include-changed`): a module request lists each included
folder again with the stored arguments of its `include` line and refuses
when the modules differ from the stored ones, or when the file of a listed
module without a declaration changed. It also refuses when Genes could not
read the roots: an option that it does not know, `--next`, `--each` or
`--run`, an `include` argument out of its place, or a listed module
that was not in the stored program and whose file changed while the full
request ran.

A listed file without a declaration (genes-f8vc.14.24, review round 3 of
#269): after typing, the full request notes what Haxe parsed for each listed
file whose module has no declaration in the program: the content of the
first walk when the file did not change since, else `unknown`, which makes
the next full request parse the file again. With an init macro before
`genes.Generator.use()` that can type a module, such a file is `unknown`,
and the roots are unknown, when Genes had not proven its content at the
first walk. The rows:

- `roots-declarationless-race` (`-dce full`): `mr/inc/Late.hx` holds a
  `@:keep` class that calls `mr.Button.unused()`. In step 2 `mr.Strip`, an
  init macro given after `genes.Generator.use()`, removes the class after
  Genes walked the folder and before Haxe's walk, and puts it back after
  typing with the same modification time (`touch -r`); the session
  invalidates only `mr/Button.hx`. The cold build of the step sees the same
  save, so both are equal. Step 3: the module request is refused
  (`include-changed`, the file changed while the request ran); on 339b4855
  its full request kept Haxe's parse without the class and differed from
  cold (`mr/Button.ts`, `mr/inc/Late.ts`). Now it equals cold, and step 4
  previews;
- `roots-declarationless-race-root-class-path`: the same race in the folder
  of the request (the class path that Haxe has without `-cp`), where the
  walk spells the file `./rootinc/Late.hx` and Haxe's positions spell it
  `rootinc/Late.hx`. A fix that looks up only the walk's spelling still
  differed from cold in step 3;
- `roots-declarationless-early-macro` (`noInvalidate`): an init macro before
  `genes.Generator.use()` loads `mr.inc.Late`, which is all inside
  `#if macro`. The first module request is refused (`include-changed`: Genes
  has not proven the file) and the full request is refused once
  (`GENES-MODULE-REQUEST-003`); then a module request previews. In step 3 a
  module request parses the file, and a save in the same second turns
  `#if macro` into `#if !acro`. On 339b4855 the full request kept the old
  parse and differed from cold (`mr/Button.ts`, `mr/inc/Late.ts`); now it is
  refused once and then equals cold;
- `roots-early-macro-module-restore` (`noInvalidate`, review of #270 on
  4c78e5d2): an init macro before `genes.Generator.use()` loads
  `mr.inc.Late` in every request, and only a full request with records
  notes what Haxe parsed. In step 3 a save removes the `@:keep` class, the
  module request parses the file (`source-changed`), and a second save in
  the same whole second puts the class back. On 4c78e5d2 the full request
  was refused once and then differed from cold (`mr/Button.ts`,
  `mr/inc/Late.ts`): the digest was the noted one and only the file status
  differed, so nothing made Haxe parse the file again. Now a full request
  also parses again a file whose status differs from the noted one;
- `roots-early-macro-display-restore`: the same with an editor request with
  the session's defines (`json-session`) in place of the module request.
  It was equal to cold on 4c78e5d2 too (Genes also runs in that request);
  the row guards that route. Its full request is refused once;
- `roots-empty-order` (`-dce std`): seven files that are all `#if macro`.
  The `root empty` lines of the records text are sorted by module; on
  339b4855 they followed the order of the folder listing (APFS:
  `mr.inc.Zeta` before `mr.inc.Beta`). The gate checks this order after
  every full request.

The `std-inline-reach` groups (genes-f8vc.14.26) hold modules that only an
inline call or a macro call brings into the program. Haxe types such a call
in the caller and leaves no reference to the callee's class in the typed
body, but it still loads the callee's module, and a full build writes its
file. Before the fix `DceStdUses.dependenciesOf` read only typed bodies and
import lines, so no module that stays was known to load the callee, and
every `-dce std` module request was refused (`module-may-leave`; measured on
Caffeine, 0 of 18 edits previewed). Now Genes also reads Haxe's own list of
the modules that each module loads (`HaxeDependencies`, written with
`-D dump-dependencies` beside the descriptor):

- `std-inline-reach`: `mr.reach.ViaInline` calls the inline
  `Codec.assume`, `mr.reach.ViaFinal` reads the inline constant
  `Names.CITATION`, and `mr.reach.ViaMacro` calls the project macro
  `Twice.twice`. A literal edit of `mr.Button` and of each of the three
  modules previews, byte-identical to cold (each was `module-may-leave` on
  ad63a932, run with `--observe` and `GENES_TEST_SOURCE`). Removing the
  only call is still refused (`module-may-leave`, the reason names the
  callee): a full build then drops its file;
- `std-inline-reach-caffeine-shaped`: Caffeine's three shapes.
  `app.read.ReadModel` calls `genes.ts.Json.value`, whose
  `Json.checkedValue` reaches `genes.ts.JsonCodec` only through the inline
  `unsafeAssumeJson`, and reads `app.graph.ReferenceCard.CitationProperty`,
  a `public static inline final` of another package. `app.read.Typed`, which
  an `include` line adds, calls the Genes macro `genes.ts.TypeArguments.call`.
  `--macro genes.js.Async.enable()` gives every class a global build
  macro, as in Caffeine's development build. Literal edits of `mr.Button`,
  `app.read.ReadModel` and `app.read.Typed` and a structural edit of
  `app.read.Typed` preview (each was `module-may-leave` on ad63a932; on
  d64d0ee2, which distrusted every line of Haxe's list that is listed once
  for a module that ran any build macro, all but the `app.read.ReadModel`
  row still were); removing the only read of the constant is refused
  (`module-may-leave`, naming `app.graph.ReferenceCard`).

The `review-` groups come from the review of genes-ts #272 (round 1, on
7447d44d). `mr.reach.Built` has `@:build(mr.reach.Model.build())`;
`mr.reach.Model` has a runtime `label()` and, inside `#if macro`, the static
`build()`, so Haxe's list of `mr.reach.Built` names `mr/reach/Model.hx` for
a module of its macro context. `mr.reach.User` is the only module that calls
`Model.label()`, and the last row removes that call:

- `review-plain-build`: the build macro does nothing (a control,
  `module-may-leave` on 7447d44d too);
- `review-build-removes-meta`: the build macro removes its own `@:build`
  metadata. On 7447d44d the line counted and the preview kept
  `mr/reach/Model.ts` (`STALE` with `--observe` and `GENES_TEST_SOURCE`);
- `review-build-registers-own-file`: the build macro registers
  `mr/reach/Model.hx` with `registerModuleDependency`, so the line is listed
  twice. On 7447d44d "listed twice" counted, and the preview was `STALE`.

Each first row (a literal edit of `mr.Button`) previews, and each last row
is now `module-may-leave`: a line listed once counts only when its file was
no module of the macro context in the request that typed the dependent,
twice only when the module has a macro function, and never when the file is
a second entry of the program's list.

Round 2 of that review added `review-build-removes-meta-session`: the same
build macro with `-D dump-path=../session-dump`, the define that the Genes
development session gives (`HAXE_DEPENDENCIES_FOLDER`). Its first row checks
that Haxe wrote both lists into that folder, that Genes deleted nothing
there, and that no `dump` folder was made in the working folder. The first
row of each group without that define checks that Genes deleted the two
files of the shared `dump/macro` folder of the working folder and left the
folder (on 4cf8ed42 Genes also deleted the empty folders, which another
process could be writing into). A row for a module whose program part has
only typedefs could not be built: Genes prints such a module only for a
signature that names the typedef, and removing that name is refused before
the `module-may-leave` check (`public-shape-changed`).

The review of #272 round 3 (genes-f8vc.14.35) hardened the rule. A line
listed once no longer counts for a module without a class or enum in the
program. No row shows it: such a module (typedefs and a macro-only class)
gets a file only through a reference to the typedef, and removing that
reference is refused before the `module-may-leave` check, by
`public-shape-changed` for a public signature, or by `walkTargetFailure`
(`walk-target-removed`) for a private signature or a body.

For `edges` (`module-may-leave`), the blocks of a file that is an entry of
Haxe's list more than once count together only when every other entry is a
`genes.ts.Imports` holder that the file's own module made (genes-f8vc.14.41).
Such a file also holds a type that a macro defined (`Context.defineType`
takes the file of the module being typed, or of the module that its
`moduleDependency` names). `Imports.hx` records the module whose typing made
each holder (`@:genes.importDefiner`), and Haxe gives the holder that
module's file, so Genes compares the entry count with one more than the
holders that name the module; positions play no part, and only a class of the
package `genes.ts.imports` counts as a holder
(`probe9-hand-written-definer-metadata` writes the same metadata on a project
macro's type: it does not balance the extra entry, and the row is refused).
Each module makes its own holders: the name of a holder includes the module
whose typing made it (genes-f8vc.14.43, see the shared-holder rows below). A
module that inlines a function of another module that calls
`genes.ts.Imports` loads that module's holder; its own file has one entry,
and its block counts as before. The same count decides whether a line of
another module that names the file counts: the file may be an entry once, or
once more than the holders of its module
(`probe9i-importer-reached-through-inline-constant`). Any other macro-defined
type with that file adds an entry, and then no block counts for `edges`: a
module with such a type in its file carries no edge from Haxe's list. Two
merges tried in the review of #274 (by position, 979f8a64 and 932c1823) each
gave a stale preview, and a51bf6b6 counted no block of such a file.
`macroModules` works in the opposite direction (`opaque-macro` refusals), so
`HaxeDependencies.collect` always merges every block of a file into
`macroModules` and keeps every listed dependency with a macro function
regardless of caller or callee entry count. The rows:

- `probe5-inline-and-import-holder` and
  `probe5-inline-and-import-holder-a-package`: `<pack>.ViaBoth` calls the
  inline `Codec.assume` and owns a holder of
  `genes.ts.Imports.namedImport`. The literal edit of `mr.Button` previews
  (it previewed for `mr.reach` only on da5b15e7, where the order of the list
  decided, and was `module-may-leave` on def4b46f and a51bf6b6, which
  counted no block of such a file). The literal edit of `ViaBoth` previews,
  and removing the only inline call is refused. 16 Caffeine files use
  `genes.ts.Imports`;
- `probe7-explicit-module-dependency`: the project macro
  `Gen.companion('on')`, called by `mr.reach.Definer`, defines the extern
  class `mr.reach.OwnerCompanion` with
  `Context.defineType(def, 'mr.reach.Owner')`, a position in `Owner.hx`
  and a field of type `mr.reach.Hidden`, which nothing else names. When
  `Definer` stops making the companion (`'on'` to `'of'`, no other typed
  change), cold drops `mr/reach/Hidden.ts`: the row was `STALE` on
  da5b15e7 and on 979f8a64 and is `module-may-leave` now. With
  `WarmMacroDefinerGuard` (genes-f8vc.14.39), the group also exercises an
  unrelated edit of `mr.Button` and an edit of `mr.reach.Owner` (the
  `moduleDependency` target): the module request refuses with
  `module-may-leave` and the warm full request invalidates `Definer.hx`
  before typing so `OwnerCompanion` and `Hidden.ts` stay byte-identical
  to cold. After `Definer` stops making the companion, the guard clears
  its scope so a subsequent edit of `mr.Button` previews and only retypes
  `mr.Button` and `mr.Main`;
- `probe8-displaced-holder-and-module-dependency` (Fable on 932c1823): the
  same with the companion positioned in `Definer.hx`, `mr.reach.Other`
  calling a project macro that returns a `namedImport` call positioned in
  `Owner.hx` (a holder positioned there but made while Haxe typed `Other`),
  and `mr.reach.Normal` calling `namedImport` the ordinary way. 932c1823,
  which merged a file's blocks when every other module positioned there was
  a holder, gave the companion's lines to `Owner`: the second row was
  `STALE mr/reach/Hidden.ts` there and on da5b15e7, and is
  `module-may-leave` now (also on def4b46f and a51bf6b6): the holder names
  `Other` and has `Other`'s file, so `Owner.hx` has one entry (the
  companion) more than `Owner` and its holders;
- `probe8b-multi-entry-opaque-macro` (review of #274, round 4, on 98291deb):
  a multi-entry caller (`mr.reach.ViaBoth` sorting after `genes.ts.imports.*`,
  and `a.reach.ViaBoth` sorting before it) adds a qualified call without an
  `import` line to a cached runtime+macro module (`mr.reach.MacroLib.makeText()`),
  and a single-entry caller (`mr.reach.PlainCaller`) adds a qualified call to
  a multi-entry cached runtime+macro module (`mr.reach.MultiMacroLib.makeText()`),
  where `makeText()` reads `Compiler.getConfiguration().mainClass`. On
  98291deb skipping repeated entries dropped `macroModules` too, so all three
  rows published `STALE` previews; now `macroModules` merges every block of a
  file regardless of caller or callee entry count, and all three rows are
  refused with `opaque-macro`.

The shared-holder rows (genes-f8vc.14.43 and genes-f8vc.14.44, Fable in the
reviews of #278 and of fa51ca57). A holder is the hidden extern class that
`genes.ts.Imports` defines for one import; its metadata makes Genes print
the import line. Each holder now comes from two facts only: the import and
the module whose typing makes it (the definer,
`Imports.ensureExternImportType`):

- its name is a digest of both, so each importer makes its own holder, and
  an edit of one module cannot change the holder of another;
- its position, which the import line of the source map names, is the
  start of the definer's file, not a call site. Haxe types a function body
  when something first uses it, so with a call-site position the order in
  which Haxe typed the calls of one module decided the map.

A holder has no output file, but it is a module of the stored records, and
a preview advances only the records of its own module. So the full request
stores the definer and the import of each holder, and a module request
whose module no longer makes one of its stored holders is refused
(`module-may-leave`, under every `-dce` profile); the reason names the
module and the import, for example `a.reach.First no longer imports join
from "node:path" (with genes.ts.Imports or a helper that uses it)`. This
check needs no walk over typed bodies, and it covers only the requested
module's own holders. A holder also leaves when its definer leaves the program: under every `-dce`
profile, `modulesThatMayLeave` covers both definers and any other stored module
(including hand-written extern-only modules) that the requested module stops
loading (genes-f8vc.14.46). `mr.Main` names `a.reach.First`
before `mr.reach.Second`, so a cold build types `First` first:

- `probe9b-holder-maker-drops-import`: `First` and `Second` both call
  `namedImport('node:path', 'join')`. When `First` replaces the call with a
  local function, b39e32c9 published a preview while cold also changed
  `mr/reach/Second.ts.map` (the shared holder moved to `Second`); now the
  row is `module-may-leave`. When `First` calls `namedImport` again, the
  warm full request on b39e32c9 reused the holder that `Second` made and
  differed from cold in `a/reach/First.ts.map` and
  `mr/reach/Second.ts.map`; now the module request is
  `other-modules-typed` (Haxe makes a holder that the stored records do not
  hold; the reason names its import and its definer), and the full request
  equals cold;
- `probe9c-earlier-module-adds-shared-import`: `First` starts with the local
  function, and `Second` makes the holder. When `First` adds the call, the
  warm full request on b39e32c9 differed from cold in the same two maps
  (`--observe` also fails on it, because a full request is the authority);
  now it equals cold;
- `probe9d-module-drops-its-own-import`: `First` imports `join` and `Second`
  imports `resolve`, so no holder is shared. When `First` drops its call,
  b39e32c9 published a preview whose records still held `First`'s holder,
  which the full request after it no longer had; now the row is
  `module-may-leave`;
- `probe9e-inline-holder-of-another-module`: `Second` inlines
  `First.join()`, which calls `namedImport`, so `Second` loads `First`'s
  holder. Inline code is the usual way that a module loads another
  module's holder (also a `@:generic` function, whose typed body Haxe
  copies; code that names a holder class by hand is not checked). When the
  inline function drops the call, the request is refused before the holder
  rule, because an inline body is part of the public shape
  (`public-shape-changed`, also on b39e32c9);
- `probe9f-holder-position-full`, `probe9f-holder-position-preview` and
  `probe9f-holder-position-inline`: `First` calls `namedImport` for `join`
  in `one()` and in `two()`, and `mr.Main` calls only `two()`. On fa51ca57,
  where a holder was positioned at the first call that Haxe typed, each row
  was red: after `Main` calls `one()` instead, the warm full request kept
  the holder at `two()` and differed from cold in `a/reach/First.ts.map`;
  a literal edit of `First` gave a preview whose `a/reach/First.ts.map`
  differed from cold (the module request typed `one()` first); and with
  `Second` inlining a `First` function, a moved call in `two()` gave the
  same stale map. Now all three equal cold, and the preview row checks the
  documented position: the import line maps to line 1, column 0 of
  `a/reach/First.hx` (it was red on a test copy that used the position of
  the local class instead);
- `probe9f-holder-position-macro`: the same as the first `probe9f` row, but
  `one()` gets its import from the project macro `a.reach.JoinMacro.join()`,
  whose `namedImport` literal is in the macro's own file. A holder takes
  its file from the class that Haxe is typing, not from the call: on a test
  copy that used the file of the call, the warm full request differed from
  cold in `a/reach/First.ts.map`;
- `probe9g-holder-in-dead-code` (`-dce std`): `First` calls `namedImport`
  inside `if (SERVER)`, where `SERVER` is an inline `false`. Haxe removes
  that code before Genes reads the bodies, but the macro ran, so the holder
  exists. On fa51ca57, a literal edit of `Second` was `module-may-leave`,
  because no kept body named the holder; now it previews, and so does a
  literal edit of `First`;
- `probe9h-dead-function-drops-import-full` (`-dce full`): a private
  function that nothing calls drops its `namedImport` call. On b39e32c9 and
  fa51ca57 the preview was accepted with records that still held the
  holder (and `genes.ts.Imports`), which the full request after it no
  longer had. Now it is `module-may-leave`;
- `probe9i-importer-reached-through-inline-constant` (`-dce std`):
  `Second` reads only the inline constant `First.WORD`, and `First` calls
  `namedImport`. On b39e32c9 and fa51ca57 a literal edit of `mr.Button` was
  `module-may-leave`, because `First`'s file was an entry of Haxe's list
  more than once (`First` and its holder), so the line of `Second` that
  names it did not count. Now the line counts when the extra entries are
  `First`'s own holders, and the row previews;
- `probe9j-two-holders-of-one-import`: `First` calls `namedImport` for
  `join` and inlines `Second.join()`, which does the same, so `First` holds
  two holders of one import. The preview and the full request print one
  import line (`Dependencies.pushAndGet` keeps the first holder in plan
  order). `yarn test` checks the same case in classic output at run time
  (`tests/TestImportHelper.hx`, `testTwoHoldersOfOneImport`);
- `probe9k-previews-in-a-row-with-a-holder` (`-dce std`): a preview of
  `First`, then a module request of `Second`, which loads `First`, with no
  full request between them. The second request is `other-modules-typed`
  (also on b39e32c9): Genes makes the next request type each module that a
  module request typed (`retypeLater`), so Haxe makes `First`'s holder
  again with it, and a holder with a newer stamp than the stored one never
  meets an unchanged definer;
- `probe9l-extern-only-module-leaves` (`-dce std`, genes-f8vc.14.46):
  `First` uses a hand-written extern-only module `mr.reach.PathExtern`
  (`@:jsRequire('node:path')`). A literal edit still previews; when `First`
  drops its only use of `PathExtern`, 5fa1a48f accepted a preview whose
  records still held `PathExtern`, while now it is refused
  (`module-may-leave` naming `mr.reach.PathExtern`);
- `probe9l-full-drops-holder-definer-dead`,
  `probe9l-full-drops-holder-definer-import`, and
  `probe9l-full-drops-extern-only` (`-dce full`, genes-f8vc.14.46): under
  `-dce full`, `First` stops loading a module with a `genes.ts.Imports`
  holder (from a dead private function or an unused `import` line) or a
  hand-written extern-only module in a dead private function. Literal edits
  still preview; dropping the last load is refused (`module-may-leave`
  naming `mr.reach.HolderMaker` or `mr.reach.PathExtern`), because
  `modulesThatMayLeave` now tracks stored module dependencies and holder
  definers across every `-dce` profile.

`yarn test` checks the reader of Haxe's list, also its Windows form
(`tests/haxedependencies/HaxeDependenciesProbe.hx`).

The contract with a client: a module request may leave out only what Genes
reads (`--main`, class-name arguments and `--macro include(...)` lines with
literal arguments); every other macro that adds modules must stay in it.

`--sweep` runs only the scripted sweep (group `sweep-ui`, `-dce std`): 20
generated UI modules (controls, layout, views and two shells, 40 to 150
lines) and five structural edits of each, in order: a new private function
with a call, a first use of an unused private function, a new import (on the
line of an existing import) and a use of another UI module, a new local with
a `StringTools.trim` call that `ui.core.Text` already makes, and the removal
of the first call. Each preview must be byte-identical to cold and pass the
tree check, and each full request after it must equal cold. The last lines
count the results by code and give the median times of the previews with
the load (diagnostic).

`--chain` runs only the chains (genes-f8vc.14.8): 100 chains of five of the
sweep's edits, with no full request inside a chain, in five rounds of 20
chains, each round from a new copy of the sweep program. Round 0 edits one
module five times in each chain. The other rounds mix modules: a planner
takes, in a seeded random order (modules with the most edits left first),
the first module whose request can preview, as Haxe 4.3.7's module cache
decides it (`chainPreviews`: Haxe keeps a cached module only when every
module that it depends on is the one it was typed against and is clean, and
the module that an accepted preview typed stays clean until the next request
that is not a module request). So the plan holds steps on the same module,
steps on a module that imports a module edited before in the chain, and
other steps, and it skips a module whose program holds a module that Haxe
must type again (the limit of the rule); the last lines count both.

Each round uses two warm servers: the chain server, and a reference server
with its own descriptor and its own output folder at the same depth. After
each edit the chain server runs the module request, while a cold build and a
full request of the reference server run at the same time. Every step must
preview with `records: "advanced"`; its files must be byte-identical to
cold; cold must change no file other than the module's own since the step
before; the reference tree must equal cold; and the records text of the
module request must equal the records text of the reference full request.
After each chain the chain server runs a full request: its tree must equal
cold, it must find the advanced records equal to its own (`advancedCheck:
"equal"`, `advanced` equal to the number of modules that the chain edited),
and its records text must equal the reference's. `--chain-rounds=<n>` and
`--chain-limit=<n>` run only the first rounds and chains (diagnostic);
with `--observe` the steps are printed with their results instead of
checked.

The last groups run a macro (`mr.CopyMacro`) that reads a string literal of
`mr.Probe` and changes another module that Haxe does not type again:

- in an after-typing callback: `@:mrTag` of `mr.Leaf` (m249), `@:ts.type`
  of the class `mr.TsTyped` (f1), `exclude()` of the enum
  `mr.ExclOwner.ExclE` for the literal `ext` (f2), and `@:ts.type` of a
  typedef field of `mr.TsUser` (f3);
- in an after-save callback (`Context.onGenerate(..., false)`): the f1 and
  f2 changes again (a1, a2);
- in an after-typing callback, `Compiler.define('genes.disable_native_accessors',
  '1')` for the literal `ext`, so that cold prints `mr/Acc.ts` without its
  native getter (d1). d1-full runs the same edit with full requests only.

Each case runs twice: with the macro given after
`--macro genes.Generator.use()` and before it. Haxe runs after-typing
callbacks in reverse order of registration, so a macro given after
`Generator.use()` runs before the after-typing passes of Genes, and one given
before it runs after them. The expected refusals are:

- `session-changed`: the metadata comparison or the session key saw the
  change (m249, f1, f3 and d1 with the macro after `Generator.use()`);
- `target-facts-changed`: the declaration facts differ (m249, f1 and f3
  with the macro before `Generator.use()`, f2, a1 and a2 in both orders);
- `defines-changed`: the defines differ from those of the session key (d1
  with the macro before `Generator.use()`; also its second step, because the
  define stays set while the literal is `ext`).

Each group starts with a second full request, because the metadata
comparison compares with the earlier request, and then previews a literal
that the macro does not read.

After each accepted preview the gate also runs the tree check: cold must
differ from the last full tree only in the previewed module's files and
maps. A change of any other file means that a preview left the published
tree stale. The final line counts the previews that passed it.

The `stat-` groups check how Genes knows that the files of the stored
program still hold what Haxe typed (genes-f8vc.14.11). A full request reads
and hashes every file of the program and keeps, with each proven digest, the
file status: size, modification time, change time and inode. Genes reads the
status before and after the bytes and keeps it only when both reads are
equal, so a save during the read leaves no status. A module request does not
read a file again when its status equals the kept status and the kept
modification and change times were older than that read by more than the
grain (2 s). This is git's rule for its index. Every other file is read and
hashed. The report lists the files that were read (`hashedSources`) and
counts the trusted ones (`trustedSources`).

Why the rule holds: the system sets the change time to its clock at every
change of a file (bytes, times, name or rights), and no tool can set it. A
change after the read gives another change time. A change during the read
gives a change time within the grain of the read, and the rule never trusts
such a status. The rule trusts four things:

- the system clock is not set back;
- file times come from this machine's clock (a local file system, not a
  network share with another clock);
- the file system moves the change time at every change (FAT and exFAT may
  not);
- nobody restores a file below the file system.

On Windows the change time is the creation time, so Genes reads every file
there.

The groups (`stat-rule` sends no `server/invalidate`, so that Haxe's own
whole-second check misses its saves):

- `stat-rule`: after the files settle, a Button edit previews with every
  unchanged fixture file trusted. Then three saves of `mr/Theme.hx` that
  Haxe cannot see must be read and refused with `source-changed`: same size,
  modification time and inode (only the change time moves); another file
  (another inode) with the same size and time; and the same kind of save
  when the kept status was read inside the grain (a modification time in
  the future). A status read inside the grain is read even when nothing
  changed.
- `stat-save-and-revert`: `mr.Flip`, an init macro after
  `genes.Generator.use()`, saves `mr/Button.hx` after Genes read it and puts
  the old text back after typing. The digest is the same before and after
  typing, but Haxe typed the other text: the change time makes the file
  unknown (`stale-source`), and the next request previews. This works only
  where the change time is finer than a second (APFS, ext4); on HFS+ or
  ext3 a save and a revert in the same second keep the change time.
- `stat-first-seen`: a new module that the full request types for the first
  time stays unknown, even when it is older than the grain, because Haxe may
  have parsed it outside the reads of Genes (a failed request, or an init
  macro given before `genes.Generator.use()`). The next module request is
  refused once (`source-changed`), and after the next full request it
  previews.
- `stat-deleted-import-hx`: a module request sees a deleted `import.hx` by
  its missing status (`source-changed`), and the full request after the next
  one makes Haxe type nothing again.

The `early-init-` groups check init macros given before
`genes.Generator.use()` (genes-v54c). Haxe runs init macros in the order of
the arguments, so such a macro runs before Genes reads any file. When it
types a project module by name, Haxe types that module from its cached text,
and a save that Haxe's whole-second check missed reaches neither the request
nor Genes. No macro can see what an earlier macro typed, so Genes reads the
arguments: every init macro before `genes.Generator.use()` can type a module,
except calls of a few `haxe.macro.Compiler` functions that type nothing
(`nullSafety`, `addMetadata`, `addGlobalMetadata`, `define`, `keep`,
`addClassPath`, `allowPackage`, and `include` and
`server.setModuleCheckPolicy`, which defer their typing). Metadata that
these calls add, such as `@:build(...)` or `@:using(...)`, runs only when a
type is built, and Genes reads the files before anything is built, also
before it types its own helpers `genes.Register` and `js.Boot`. Macro text
with conditional compilation (`#`) counts as able to type. With such a
macro, a request after a change of a file (digest or file status) is
refused once:
a full request stops with `GENES-MODULE-REQUEST-003`, publishes nothing and
writes a records report with `stored: false`; a module request is refused
with `init-macro-before-genes`. Genes has made Haxe read the changed files
again, so the driver sends the same request again, once, as a client must,
and that request is checked as usual. A client reports a second refusal
instead of sending the request again: it means that a file changed again in
between (for example because an init macro or a tool writes a source file
at every request, which makes every request refuse) or that Genes still could
not prove Haxe's cached typing matches disk. No shipping client asks
for module records yet. A step names the refusal that it expects
(`initRefusal`); any other one fails the gate. In the first groups,
`mr.Early` calls `Context.getType('mr.Fresh')` and no `server/invalidate` is
sent:

- `early-init-mtime-kept`: no edit refuses nothing; a save of `mr/Fresh.hx`
  that keeps the modification time refuses the full request once; a text
  edit of `mr/Button.hx` and a second such save of `mr/Fresh.hx` each refuse
  the module request once, and it previews when sent again;
- `early-init-same-second`: a save that moves the modification time inside
  the same whole second;
- `early-init-inline-macro` (genes-f8vc.14.22): the same init macro written
  as one argument, `--macro=mr.Early.install()`, which Haxe 4.3.7 accepts
  and keeps as one argument in `Compiler.getConfiguration().args`. Genes
  reads the init macros with `HaxeArguments.read` (`initMacros`), so this
  spelling counts like `--macro mr.Early.install()`, and an argument that
  Genes cannot read counts as an init macro that can type. A save that
  keeps the modification time refuses the full request once; a second one
  refuses the module request of `mr.Fresh` once, and it previews when sent
  again. On d1f7735f, where Genes looked only for `--macro` as an argument
  of its own, the module request was not refused by this rule
  (`stale-source` instead);
- `early-init-dependency-changed`: `mr.Fresh` reads `mr.Theme`, and a save
  of `mr/Theme.hx` that Haxe sees comes with the save of `mr/Fresh.hx`, so
  Haxe types `mr.Fresh` again in the init macro from its old text. The
  stamps of `GenerationChangeSet` cannot show this case, because the module
  was typed again;
- `early-init-not-typing`: the init macro before `genes.Generator.use()`
  is `define(...)`, so nothing is refused, and Genes makes Haxe read a save
  that keeps the modification time itself, as before.

The `early-init-global-` groups give only an allowed `addGlobalMetadata`
call before `genes.Generator.use()`, whose metadata loads `mr.Fresh` when a
type is built (review of genes-ts #254), with a save that keeps the
modification time:

- `early-init-global-build-register`: `@:build(mr.EarlyBuild.build())` on
  `genes.Register`, where the build macro calls `Context.getType('mr.Fresh')`.
  Genes reads the files before it types `genes.Register`, so nothing is
  refused and the full request equals cold. A later module request of
  `mr.Fresh` is refused with `other-modules-typed`, because
  `genes.Register` depends on `mr.Fresh`;
- `early-init-global-using`: `@:using(mr.Fresh)` on `genes.Register`;
  nothing is refused;
- `early-init-global-build-all`: the same build macro on every type. In
  the first request it also ran for standard types, so they depend on
  `mr.Fresh`. Haxe loads `StdTypes`, `String`, `Array` and `haxe.EnumTools`
  from its cache with every dependency before any init macro, so `mr.Fresh`
  arrives as the object of the first request, with its old stamp
  (`GenerationChangeSet.keptModules`). The full request stops once with
  `GENES-MODULE-REQUEST-003` before it publishes (`keptStaleModules`), and
  equals cold when sent again;
- `kept-stale-global-build-after-genes`: the same macro given after
  `genes.Generator.use()`, with a save that keeps the modification time and
  one in the same whole second: each full request is refused once the same
  way, because this path does not depend on init macro order;
- `kept-stale-global-build-module-then-full` (genes-t1oy): the same macro
  given after `genes.Generator.use()`, a visible save of `mr/Fresh.hx`, a
  refused module request for `mr.Fresh` (`other-modules-typed`, which also
  retypes `StdTypes`), and then full requests with no edit: `provenSource`
  preserves settled unchanged `StdTypes.hx` instead of downgrading it to
  `unknown`, so none of the no-edit full requests stops with
  `GENES-MODULE-REQUEST-003`;
- `kept-stale-unproven-reason` (genes-t1oy): the same macro given after
  `genes.Generator.use()`, with a same-bytes save-and-revert keeping mtime
  (`StatusChanged`) and a same-mtime edit of `mr/import.hx`
  (`ImportHxChanged`): `keptStaleModules` still refuses once for soundness,
  the `GENES-MODULE-REQUEST-003` message reports that Genes could not prove
  Haxe's cached typing matches disk instead of falsely claiming `mr/Fresh.hx`
  changed or that Haxe's file-time check missed a save, and the single resend
  converges;
- `kept-stale-import-hx-relative-cp` (genes-t1oy): the same macro under a
  relative `-cp src`, where `mr/Fresh.hx` observes an `import.hx` alias and
  `mr/import.hx` is retargeted from `mr.TagA` to `mr.TagB` with mtime kept:
  normalized absolute-path matching flags `ImportHxChanged`, refuses once with
  a truthful non-content message and matches cold on resend; the next full
  request refuses once for first-seen unproven `mr.TagB` (`Unproven`, again
  with a truthful non-content message, matching `stat-first-seen`), and the
  following no-edit full request settles with zero retyped modules.

On Genes before the fix, the full request after each of these saves
(except in `early-init-not-typing`) differs from cold in `mr/Fresh.ts` (run
with `GENES_TEST_SOURCE`). The
groups of `mr.CopyMacro` given before `genes.Generator.use()` are refused
once after each edit too, because Genes cannot prove that `mr.CopyMacro`
types nothing. When sent again, f3 is refused with `session-changed`
instead of `target-facts-changed`: the refused first request already ran
the macro, and its write of the typedef field's metadata stays on the
cached declaration, so the metadata comparison sees it first. Either code
refuses the preview; the other cases keep their code.

The `display-` groups check an editor request between two full requests
(genes-lnrv), with a save of `mr/Fresh.hx` that keeps the modification time
and no `server/invalidate`. The editor request types the whole program and
generates nothing. Without the descriptor define it has other defines, so
Haxe types the macro classes of Genes again for it, and their
`@:persistent` fields start again from their first values in the next full
request, while Haxe keeps the modules of the full requests. Genes therefore
stores what it knows about Haxe's cache beside the descriptor
(`<descriptor>.typed-sources.json`: the content that Haxe last typed for
each file, the files that a module request typed alone, and the modules
whose roots a failed request left) and reads it again in the first request
of a new macro state, if that request has the same defines and runs in the
same Haxe process. The process is named by a token in the process
environment (`GENES_TYPED_SOURCES_<defines key>`), which Haxe does not
reset; a new process starts without it and holds no module, so its first
request knows no file, which is exact. A new macro state that finds no facts
of its own process makes Haxe parse every source file again once. Rule: one
Haxe process per descriptor path; a cold `haxe` run must not pass the
session's descriptor define. The file is written as a temporary file and
renamed.

- `display-cold-run`: a save that keeps the modification time, then a cold
  `haxe` run with the session's descriptor define, which writes the facts
  with its own token, then an editor request. The full request makes Haxe
  parse every file again and is refused once with
  `GENES-MODULE-REQUEST-003` (the standard types that Haxe loaded before
  Genes ran), then equals cold; the next request types no module again. On
  f8627591 (the first version of this fix) every full request published the
  old `mr/Fresh.ts`;
- `display-new-server`: the server is restarted and `mr/Fresh.hx` saved
  while it is down, with an init macro before Genes that types `mr.Fresh`.
  The first request of the new process is not refused and equals cold. On
  f8627591 it read the facts of the old process and was refused by the init
  macro rule;

- `display-cli`: `--display Main.hx@0@diagnostics` before a save, after a
  second save, and once without an edit. Each full request equals cold at
  once, nothing is refused, and Haxe types no module again after the
  request without an edit (`fullTypedAgainModules`), nor in the next one
  (`fullTypedAgain`);
- `display-json`: the JSON-RPC method `display/diagnostics`, before and
  after a save;
- `display-json-session`: `display/diagnostics` with the descriptor define,
  so Genes runs in it and Haxe keeps its typing in the cache of the full
  requests; with saves and saves back. It passed before the fix too; it
  guards that such a request does not count as a published one;
- `display-dependency-changed`: a save of `mr/Theme.hx` that Haxe sees
  makes Haxe type `mr.Fresh` again from the text that it parsed before; no
  stamp can show this case;
- `display-none-no-edit`: five full requests without an edit or an editor
  request. Haxe types no module again; the rows give the time of such a
  request;
- `display-global-build-all`: the global build macro of
  `early-init-global-build-all`, so Haxe loads `mr.Fresh` with the standard
  types before Genes runs. The full request is refused once with
  `GENES-MODULE-REQUEST-003` (`keptStaleModules`), as without the editor
  request, and equals cold when sent again.

On Genes before the fix, the full request after the editor request in each
group except `display-json-session` and `display-none-no-edit` differed
from cold in `mr/Fresh.ts`, and the request after it was right.

The `failed-` groups check a request that fails with a type error
(genes-u8fq). `mr/Fresh.hx` gets a type error, and a request fails. Then
the file is saved back to the text of the last successful request, with the
modification time of the failed save kept, and no `server/invalidate` is
sent. Haxe keeps the parse of a file also when the request fails, and its
whole-second check cannot see the second save. The digest of the file now
equals the one that Genes last proved. So Genes now notes each file that it
makes Haxe parse again as unknown before typing (`unproveParsed`), and only
a request that types the program proves it again. A step with `typeError`
expects the cold build, its module request and its full request to fail;
the warm full request must report each error line of the cold build and
publish nothing.

- `failed-revert-full`: a full request fails; the next full request equals
  cold at once; a request without an edit types no module again; then a
  text edit of `mr.Fresh` previews as usual;
- `failed-revert-module`: the module request and the full request of the
  failed text fail; the next module request previews, and so does one
  without an edit;
- `failed-then-other-edit`: an edit of `mr/Button.hx` while `mr/Fresh.hx`
  still has the error fails again, as cold does; the save back then equals
  cold;
- `failed-display-session`: `display/diagnostics` with the session's
  defines after the failed save and after the save back. It passed before
  the fix too; it guards that the editor request does not hide the old
  parse;
- `failed-display-cli`: `--display ...@diagnostics` without the descriptor
  define after the save back, so the next full request starts Genes with
  new macro state and reads the unknown mark from the stored cache facts;
- `failed-lost-facts` (genes-6n6g): the facts file is deleted, an editor
  diagnostics request resets macro state, and `mr/Fresh.hx` is saved with a
  type error keeping its modification time; the full request warns
  `GENES-MODULE-REQUEST-004`, fails, and records scanned classpath files as
  `unknown-lost-facts`, then saving back recovers across another CLI
  diagnostics reset, prunes unloaded classpath entries, and settles to zero
  retyped modules;
- `failed-lost-facts-module` (genes-6n6g): same lost-facts failure on a
  module request for `mr.Fresh`, followed by saving back across a CLI
  diagnostics reset and recovering cleanly;
- `failed-lost-facts-module-early-init` (genes-6n6g): lost-facts module
  request with an early init macro (`--macro mr.EarlyButton.install()`) and a
  failing dependency (`mr/Dep.hx`) records non-target stale files before the
  failure, refuses once on recovery (`GENES-MODULE-REQUEST-003`), recovers,
  and prunes all unloaded classpath entries from `.typed-sources.json`;
- `failed-lost-facts-import-hx` (genes-6n6g): lost-facts failure triggered by
  a same-mtime edit to `mr/sub/import.hx`, followed by saving back and
  settling cleanly.

On Genes before the fix (f3a1a8ed), every group except
`failed-display-session` failed at the step after the save back: the
request failed again with the old error `Float should be String`.

Limits, not covered: a module that Haxe typed in a request whose cache facts
Genes did not keep (a full request without module records in the same
process before the first one with them); a file that Genes does not know
yet (a new module) and that Haxe first parsed in a request that failed,
then saved again in the same whole second without `server/invalidate`; and a process that a macro of the
server starts, which inherits the process token. A typedef copy key
(`<file>:<min>:<max>@<typedef>/<fieldPath>`, `SignatureCache.copyMarkIndex`)
assumes that a typedef key holds neither `@` nor `:`. A program with an `@:rtti` class
adds no stamps and leaves the incremental path, so a module that Haxe keeps
from its cache there is not checked. On APFS a replaced file also gets a new change
time, so the inode check is a second guard there, not the only one. No group
can force a save between the bytes and the status of one read; the two
status reads are checked by review only.

The last lines of the gate give the median `digestMs` of the module
requests and the median load per CPU; they are diagnostic only.

`--only=<text>` runs the groups whose name contains the text;
`GENES_TEST_SOURCE=<folder>` runs them against another Genes source folder
(for example an older commit, where they fail).

How a module request relates to the full incremental path:

- It shares the metadata comparison of `GenerationChangeSet` (a changed
  metadata epoch changes the session key: `session-changed`), the define
  check `GenerationChangeSet.definesChangedAfterTyping` (the full path then
  turns its generation shadow off; a module request is refused with
  `defines-changed`), and the step decision of `genes.WalkTarget`.
- The declaration-facts check is its own. It reuses two texts of other
  owners (`WalkTarget.inputsText` and the metadata text of
  `ModuleFingerprint.addDeclaration`) and reads them in `afterSave`, after
  every after-save callback that was registered before the save phase and
  before dead-code elimination (`target-facts-changed`).
- It never takes stored walk steps (Stage 3, slice S2) and writes nothing
  into the generation cache, so the full request after each step still
  checks the stored walk against a live one.

Not covered (the same list as `ModuleRequest` and docs/ARCHITECTURE.md):
metadata that only a typed body holds; a module that Haxe keeps from its
cache in a program with an `@:rtti` class; a module that Haxe typed in a
request whose cache facts Genes did not keep (see above); a change that a
macro makes by name
to a module outside the request's program; an after-save callback that
another after-save callback registers while the save phase runs, when it is
registered after the callback of Genes; and a file that a macro reads in a
module outside the request, other than `import.hx` and resources. A
redefined extern module (a `genes.ts.imports` holder that the requested
module makes again) is covered by the shared-holder rows (`probe9b` to
`probe9k`), and the shadow gate covers its fingerprint for full requests.

`--keep-control` also roots one module request with `--macro keep(<module>)`
instead and prints whether the next full request differs from cold (it does:
the kept class keeps a field that a cold build drops). That line is an
observation, not a pass condition.

## Request measures (genes-f8vc.14.33)

Wall time on a loaded host varies by 160% or more, so it cannot show that one
Genes change makes a request cheaper. A request whose descriptor has
`"requestMeasure": true` therefore reports units that repeat under load, in a
`measure` field (`genes.incremental.RequestMeasure`). The field is in the
module request report (`<descriptor>.report.json` of a module request), in the
generation report of a full request (`<descriptor>.report.json`), and in the
records report (`<descriptor>.module-records.json`). The records report is
written last, so it holds the measure of the whole full request. Without the
descriptor field the reports have `measure: null`, and Genes reads no clock
and counts nothing.

The measure is opt-in because it costs retired instructions: 6.5% of a full
request and 4.0% of a module request of the fixture program (medians of 20
paired runs with `--measure-off-b`; 95% intervals 5.4% to 7.2% and 3.7% to
4.4%). The development session sets the field with `processCounters: true`
while generation reuse is active. The cost falls on the phases that start
most often, so their share is too large: `genes.after-typing.pass.signatureCache`
starts 69 times in the fixture module request, and each start reads the
clocks.

| Field | Unit | Meaning |
| --- | --- | --- |
| `format` | number | Format of the object, now 1. |
| `cpuMs` | ms | CPU time of the Haxe process from the start of `Generator.use()` to the report. |
| `words` | OCaml words | Words that the process allocated in that span (minor plus major minus promoted words of `eval.vm.Gc.counters()`). |
| `minorCollections` | count | Minor collections in that span. Compare two `words` values only when this count is close too. |
| `processCpuStartMs`, `processCpuEndMs` | ms | CPU time of the process since it started, when the measure began and at the report. |
| `unnamedCpuMs` | ms | Self CPU time of the catch-all phases `genes.after-typing`, `genes.on-generate` and `genes.generate`: Genes work that no smaller phase names. |
| `work` | counts | Exact work counts, below. |
| `phases[]` | | Each phase once, in start order: `name`, `calls`, self `cpuMs`, self `words`, self `work`. |

Work counts (`work`, also per phase):

| Count | What one unit is |
| --- | --- |
| `afterTypingDeclarations` | A declaration that the Genes after-typing walk visited (`AfterTypingPasses.run`). |
| `generateDeclarations` | A declaration of Haxe's list that the generate hook visited (stamp loop of `Generator.use()`, `Generator.typesPerModule`). |
| `bodyReads` | A copy of a typed body from Haxe (`ClassField.expr()`). |
| `bodyFunctions` | A function whose body was copied at least once; `bodyReads / bodyFunctions` is the number of copies per body. |
| `printerNodes` | A typed expression that a printer printed (`ExprEmitter.emitExpressionPos`). |
| `plannerNodes` | A typed expression whose children a plan walk visited (each `iter` in `NamePlan`, `TsNarrowingPlan` and the other plans). |
| `factNodes` | The same for the walks of the incremental checks (`ModuleRequest.referencesOf`, `skeletonOf`, `DceStdUses`). |
| `recordsRead`, `recordsWritten` | A module record or generation cache entry that the request read or wrote. |

Phases follow the order in which Haxe runs the hooks: `genes.init` (the init
macro), `haxe.typing`, `genes.after-typing` (the Genes after-typing callbacks),
`haxe.filters`, `genes.on-generate` (the callbacks before and after Haxe saves
the class state), `haxe.dce` and `genes.generate`. Haxe 4.3.7 runs
after-typing callbacks in reverse order of registration and before-save and
after-save callbacks in order of registration; `Generator.measureHooks`
explains how the boundaries are placed. An after-typing callback of a macro
given after `Generator.use()` counts in `haxe.typing`, and one of a macro
given before it counts in `haxe.filters`.

Nested phases:

- in `genes.after-typing`: `genes.after-typing.stamps` (the change set),
  `.walk` (with `.members` and one `.pass.<name>` for each class pass, such as
  `.pass.signatureCache`), one `.declarations.<name>` for each declaration
  function, `.report` and `.module-directives`;
- in `genes.on-generate`: `genes.on-generate.stamps` and
  `genes.module.after-save`;
- in `genes.generate`: every `genes.util.Timer.timer` phase (for example
  `genes.plan.inventory`, `genes.emit.implementation`, `emitClass`), and
  `genes.module.roots`, `genes.module.references`, `genes.module.check`,
  `genes.records.advance`, `genes.records.store`, `genes.shadow.start` and
  `genes.shadow.commit`;
- `genes.module.digest` wherever a source file is read and hashed.

A phase reports its self cost, so the phases add up to `cpuMs` and `words`.
The two parts of a request outside the measure are `haxe.before-genes`
(`processCpuStartMs` minus the process CPU time before the request) and
`haxe.after-genes` (the process CPU time after the request minus
`processCpuEndMs`). Only a reader that reads the process counters from
outside can compute them. Haxe's periodic collections land there: one full
request in three spent 26 to 33 ms of CPU time in `haxe.after-genes`, and one
module request 344 ms in `haxe.before-genes`.

Retired instructions are read from outside the Haxe process, before and
after each request (`readProcessCounters` in
`tooling/src/session/process-counters.ts`): on macOS `proc_pid_rusage`
(`ri_instructions`, no root) through `node:ffi`; on Linux they are
unavailable and only the CPU time is read from `/proc`. The development
session does this with `processCounters: true` and emits `request-measured`.

Limits of `words`: OCaml 5.1 (Haxe 4.3.7) adds the free rest of the minor
heap to the minor words at each minor collection. Genes empties the minor
heap when a measure starts (`Gc.minor()`), so equal work in one run gives
equal words (three equal module requests: 20,554,052 words each). A smaller
change of work moves `words` in steps of up to one minor heap per
collection. The self words of a phase include such a step when a collection
falls in it, so per-phase words differ between runs (`genes.generate` of the
same module request: 6,149 words in one run, 235,188 in another); the total
is the stable unit. For small differences use the work counts and the
instructions.

`words` also grows slowly when equal requests repeat on one server. Equal
full requests of the fixture grew by about 38,300 words (0.13%) per request,
mostly in `genes.publish.transaction` (about 33,500, falling back every few
requests) and `genes.module.after-save` (about 2,700); the cause is not
known. Module requests on a server of their own did not grow (20,554,399
and 20,554,221 words, first and last of 40). When one server alternates
between two argument lists, each module request is preceded by a full
request, and words grew from 20.79 to 21.85 million over 80 samples. Do not
compare `words` from different runs; compare A and B inside one paired run.

The module gate checks the measure (group `measure-repeats`). A full request
without `"requestMeasure"` must report no measure. With it, both reports of a
full request must carry a measure with every count and the hook phases; the
`genes.after-typing` span must hold every after-typing declaration, no
`haxe.*` phase may hold Genes work, and the phases must start in the order
`genes.after-typing`, `genes.after-typing.walk`, `haxe.filters`. Only the
order check sees swapped hook marks (the walk keeps its name under any
parent): with the two after-typing marks swapped on purpose, the group
failed with "phase start order is haxe.filters, genes.after-typing.walk,
genes.after-typing". Then the same module request runs four
times; the last three must give equal counts and phases, minor-collection
counts within 1, and words within 0.5% (plus up to one minor heap, 262,144
words, when minor-collection counts differ by 1).

`yarn compiler-server:pair` compares two Genes sources (`--a=<src>`,
`--b=<src>`, or `--define-b=<name>` for one source with and without a
define; `--measure-off-b` measures the cost of the measure). It runs A B B A
for `--pairs` pairs (default 20) after `--warmup-pairs` dropped pairs
(default 1), with one warm Haxe server for each side (`--servers=2`, the
default). With `--servers=1` both sides share one server; each switch then
starts a new macro state without module records, so a full request comes
before each module sample. The measured request is a module request of
`--module` (default `mr.Button`) or the full request itself
(`--kind=program`, with the rolling replay audit off). For words,
instructions and CPU time it prints the median pair ratio (B1 + B2) /
(A1 + A2), its order-statistic 95% interval (the 6th to the 15th of 20
sorted ratios), and the lowest and highest. B differs from A only when the
interval leaves out 1, and a difference under about 1% is unproven after one
run. The interval covers the noise between the pairs of one run only. Each
side has its own server process, and an offset between the two processes
counts as an A-B difference: same-source medians fell between 0.998 and
1.006, and one same-source no-edit interval (1.0006 to 1.0100) left out 1.
For a small effect, run again with `--swap` (B runs on the first server, in
the A positions, B A A B, with the warm-up mirrored too; ratios stay B over
A) and count the effect only when the interval of each run leaves out 1 on
the same side. The same sign alone is not enough: with no real difference,
two runs agree in sign half the time. The runner prints this rule above the
ratios. Wall time is a report line. Beside words it prints
the minor collections of A and B. When the two sides of a pair collected a
different number of times, the words line says "uncertain: collection counts
differ" and gives the uncertainty: up to one minor heap (262,144 words with
Haxe's default, about 1.2% of a fixture module request) for each collection
of difference in a pair. The interval rule does not apply to that line.

Without `--edit`, each measured module request repeats a request with no
change: Haxe types nothing again and every kept bucket of Genes hits. Such
numbers compare A with B on a no-edit request; they are not the cost of a
save. `--edit=literal` (genes-f8vc.14.40) changes the string literal
`return 'Save';` of the requested module to `return 'Sava';` and back before
each measured request, and sends `server/invalidate` for the file to each
server, so that Haxe types the module again (`typedAgainModules:
["mr.Button"]`) and Genes reads it anew. Both sides make the same edit, so
each pair stays equal in work. The runner stops when such a request gives
no preview. Example: `nice -n 10 yarn compiler-server:pair
--define-b=genes.pair_probe --edit=literal --pairs=20` (a same-source run;
give `--b=<src>` to compare another Genes source).

Haxe 4.3.7 queues a full collection after every tenth connection to a
server (`Ring.create 10` in `server.ml`) and runs it right after it closes
that connection, when the client has its answer already. Without care, a
measured request near a tenth connection pays for part of it: up to 344 ms
of CPU time before Genes when it comes right after one, or 26 ms after the
report when it is the tenth itself. The runner counts the connections of
each server and sends cheap `-version` requests until the measured request
is neither a tenth connection nor the one right after it; a request after a
collection waits for it to end. It prints, for each position of A B B A,
the samples with more than 12 ms of CPU time outside Genes (before the init
macro or after the report) and the highest such time. A periodic
collection would show as 26 to 344 ms. What remains is smaller and lands
at positions 2 and 4, where the server waited through two requests of the
other side: such samples spend about 15 to 30 ms before Genes against about
7 ms, and about 4% more instructions. Both sides get it equally often, so
it widens the interval without biasing the median.

Spread of the runner with the same source on both sides (B with an unused
define, 20 pairs, load 25 to 41), instructions:

| Servers | Median | 95% interval of the median | Lowest to highest |
| --- | --- | --- | --- |
| 1 (shared) | 0.9937 | 0.9684 to 1.0425 | 0.9170 to 1.0864 |
| 2 (one per side) | 0.9983 | 0.9863 to 1.0048 | 0.4987 to 1.0124 |

The lowest single ratio of the two-server run came from a periodic
collection in `haxe.before-genes`; the median and its interval do not move
with it.

`--repeat=N` sends N equal module requests on A and prints a row per
repeat, the spread of each unit, the share of the process CPU time that
falls in a named phase, and the check of the `genes.after-typing` span.
Instructions need a built `tooling/dist`; the script runs Node with
`--experimental-ffi`. Every sample is kept in `.tmp/pair/result.json`. Run
it at low priority (`nice -n 10`) beside other work.

# The passes after typing on a warm compiler server (design and proof)

Status: design note and proof for step 3 of task `genes-d5uv`. An
independent design review accepted the direction with changes. Sections 10
to 13 say what is implemented, all off by default: the keep rule, the
plain record of the React audit, and the kept buckets of `SignatureCache` and
`PublicSurface`. Those buckets are the only typed values that `src/genes`
keeps between requests, in one owner, `genes.incremental.KeptBuckets`. Since
genes-gz0l `PublicMember.expr` copies no typed body during capture: it reads
a body only when a printer asks.

## 1. Practical result

Three Genes passes run after Haxe typed the program and before generation:
`genes.ts.SignatureCache`, `genes.PublicSurface` and the React audit
(`genes.react.ReactDiagnosticsMacro`). Without `-D genes.dev_incremental`,
on a warm Haxe compilation server each of them reads every declaration again
on every request, also the declarations that Haxe did not type again. One
real application with 1,100 modules spent 7 to 8 s there on each request
(task `genes-d5uv`, diagnostic numbers).

The design below (implemented for all three passes under
`-D genes.dev_incremental` in sections 10, 11, and 13) does that work only
for the modules that Haxe typed again, and keeps the results of the other
modules from the request that made them. Two of the passes then keep
compiler-owned values (`Type`, typed field bodies, local variable ids)
across requests inside `genes.incremental.KeptBuckets` under the keep rule
(replacing the earlier blanket rule in `docs/ARCHITECTURE.md` that both
owners are rebuilt from scratch on every request).

This note answers the question that must be settled first:

> **H2.** A value that a macro read from a declaration stays correct in later
> requests while Haxe does not type that declaration again.

Result on Haxe 4.3.7: **H2 holds** in every case of the probe, in the pipeline
of Haxe alone and with the Genes TypeScript generator. The probe also shows
when the values must be dropped, and that one simple test decides it. The
recommendation is **go**, under the rules of section 4.

## 2. Terms

- **Request**: one compilation that a client sends to a running Haxe server.
- **Declaration**: one class, interface, enum, typedef or abstract.
- **Typed again**: Haxe built a new typed declaration in this request. Haxe
  does that for an edited module and for each module that depends on it. All
  other declarations are the same compiler objects as in the earlier request.
- **Stamp**: one private metadata entry on a declaration. It names the macro
  interpreter and the request that first saw this declaration object. A
  declaration that Haxe typed again arrives without a stamp. The owner is
  `genes.incremental.GenerationChangeSet` (`@:genes.typedEpoch`, section 10).
  The probe uses its own entry.
- **Bucket**: what one pass keeps for one declaration, with the stamp that
  the declaration had when the pass made the bucket.
- **Kept**: a bucket whose stamp equals the stamp on the declaration now.
- **Session key**: the digest of the inputs that change what a pass computes
  but not always what Haxe types, such as `-D` values and `--macro`
  arguments. The incremental-generation
  design defines it (`docs/INCREMENTAL_GENERATION_DESIGN.md` section 10,
  branch `loop/stage3-design`).
- **H1**: when the result for module `A` reads a typed fact of module `B`,
  Haxe types `A` again whenever it types `B` again. H1 is an assumption of the
  incremental-generation design. The passes here need it too.

## 3. What the probe proved

Run it with `yarn test:compiler-server:kept-types`. The owner is
`scripts/test-compiler-server-kept-types.ts`; the macro is
`tests/compiler-server/probes/KeptTypeValuesProbe.hx`; the project is
`tests/compiler-server/templates/kept-types`.

The probe keeps one bucket for each declaration of the program, including the
standard library (119 declarations with Haxe alone, 126 with Genes). A bucket
holds the kinds of values that the two passes hold: the type of each field,
constructor, parameter, typedef body and enum constructor (1,364 and 1,432
types), each typed field body, and the id and type of each local variable (647
and 677 ids). It sends 36 requests for each lane through one server. In three
stages of each request (after typing; in `onGenerate`; after generation, which
is after dead-code elimination) it checks each kept bucket:

1. **Same object.** It writes one metadata entry through the kept declaration
   value and reads it through the declaration that Haxe gives now.
2. **Same text.** Each kept type and body prints the same text as in the same
   stage of the request that made the bucket. A type is printed through the
   macro values, through Haxe's own printer and after `Context.follow`, and
   the declaration that it names is read one level deep.
3. **Same as a new read.** Each kept type prints the same text as the type
   that a new read of the same place gives in this request.
4. **Same local ids.** A new read of each body gives the local ids of the
   request that made the bucket, and no id belongs to two declarations.

`RetypedModulesProbe` runs beside it. In every successful request the modules
without a stamp are exactly the modules that it reports.

| Case | Kept values | Evidence |
| --- | --- | --- |
| No edit | hold | All declarations kept. 365 (397 with Genes) kept types equal a new read after generation. 557 of 647 (587 of 677) kept local ids are in the bodies that generation reads, the same ids as in the first request. |
| Edit of another module | hold | All other declarations kept, same objects. Only the edited module is typed again. |
| The edited module | do not hold | The old bucket holds another object. None of its local ids is used again. New ids are above every earlier id. |
| A dependency edited | do not hold | Haxe types the reader again. The kept type of `Dependent.value` says `Int`; the current type is `String`. |
| Typed again because of a macro: the build macro reads a file, or looks a class up by name | do not hold | The source file is not edited. Haxe types the module again. The kept type of the generated field is wrong. |
| A module leaves the program and returns | hold | The buckets from before the absence hold the same objects. |
| Another `-D` value | do not hold | Every declaration is a new object. The `@:persistent` macro state also starts again, so no bucket exists. |
| The first `-D` values again | do not hold | Haxe types nothing again and every declaration has its old mark, but the macro state started again. Every declaration gets a new bucket. |
| A define that an init macro sets | do not hold for 19 declarations | The macro state continues. Haxe reads those modules from another cache. Their old buckets hold other objects. The other 100 (107) buckets hold the same objects, in a request with other defines. |
| That define removed | do not hold for the same 19 | `RetypedModulesProbe` reports nothing: every mark is present. The stamp comparison rejects the 19 buckets; each holds an object of the other cache. |
| A request that fails in typing | hold for other modules | The after-typing callbacks run in the failed request. The module with the error is typed again there and in the repaired request. |
| A request that fails after typing, in `onGenerate`, or after generation | do not hold for the modules that it typed | Haxe keeps no module of a failed request. The next request has no edit, but the module is typed again, and the bucket made in the failed request holds another object. Buckets of other modules hold. |
| A class first typed by a request that added no stamp | hold, but not seen | Haxe restores the saved metadata of a kept class in each request, so a later stamp is lost. The class counts as typed again on every request until its module is edited. Safe, not fast. |

Mutation check, run once by hand: with "a mark is enough" in place of the
stamp comparison, the run fails at "that define removed", because buckets of
the other cache count as kept and hold other objects.

Three findings are allowed, because the kept values are correct in them:

- **A new read after typing differs between requests.** Haxe changes each
  body after the after-typing callbacks (it lowers loops, renames locals,
  removes inlined objects) and saves the changed state. A kept declaration
  comes back in that saved state (`filters.ml:833-893` at tag 4.3.7). So a new
  read after typing in a later request gives other text and other local ids
  than the first read did. The kept bucket still holds the first read, which
  is what a cold build reads. In `onGenerate` and after generation, new reads
  are equal in all requests.
- **A kept body prints new local names.** A kept typed body addresses the live
  variable objects, so it prints the names that Haxe gave them later. Its
  structure does not change.
- **Open monomorphs.** An open monomorph is a type that Haxe has not decided
  yet. 5 (12) kept types held one when the bucket was made. Haxe decides them
  later in the same request, some of them after `onGenerate`. A kept value
  reads the decided type from then on, as a new read does. After generation,
  where Genes reads the values, no kept value differs in any request. No type
  held a lazy type when the first buckets were made.

The probe can fail. On the Python target (run once by hand, not part of the
test) Haxe's generator renames locals after Haxe saved the class state, and
the probe reported 10 changed kept bodies in `onGenerate` of the next request.
Haxe's JavaScript generator and the Genes generator change nothing there.

Facts of Haxe 4.3.7 that explain the results (read in the source at tag
`4.3.7`; the probe is the evidence, the source is the explanation):

- A local variable id comes from one counter of the process that is never set
  back (`tFunctions.ml:61-69`).
- Haxe keeps a typed module only when the request had no error
  (`server.ml:813-815`).
- A kept class returns to its saved fields, bodies and metadata in each
  request. An enum, typedef or abstract keeps metadata that a macro added
  later (`filters.ml:880-918`, `server.ml:744-764`).
- A `ClassType` or `ClassField` macro value is a copy. Its `meta` is a copy
  of the metadata list at that moment; a write through it replaces the live
  list with that copy plus the change (`macroApi.ml:981-993`).
- A `@:generic` instance copies only a fixed list of metadata from its base
  class, so it does not copy a stamp (`generic.ml:248-263`).

## 4. Rules for every pass

1. **One owner decides.** The change set stamps each unstamped declaration in
   the first after-typing callback and gives each pass the stamp of each
   declaration. It must run before the passes (an earlier draft filled it in
   the callback of `TypedModuleInventory`, which Haxe runs after them).
2. **A pass keeps a bucket only when the stamps are equal.** The bucket's
   stamp must equal the stamp on the declaration now, and the pass itself must
   have made the bucket. "The mark is present" and "the module is not in the
   typed-again list" are not sufficient (table: a define that an init macro
   sets). A stamp of an earlier macro interpreter stays valid as a name of
   that object; do not replace it.
3. **One session key for the whole store.** When the key differs, drop every
   bucket. A stamp says that the object is the same. It does not say that the
   defines are the same (table: 100 kept buckets in a request with other
   defines), and the passes read defines, for example
   `genes.ts.no_null_union`.
4. **Drop the bucket of a declaration that is not in this request.** This is
   needed for correctness, not only for memory: some entries are found by
   source position or by local id, and a stale entry could answer for a new
   declaration at the same position.
5. **Commit step.** A bucket counts only when its request reached the end of
   generation. Rule 2 rejects a bucket of a failed request only for a
   declaration that the failed request typed (table: failed requests). A
   failed request can also replace the bucket of a declaration that it did
   not type (case F2 in section 11).
6. **Kept values are read-only.** Never write metadata through a kept value;
   read a new copy of the declaration first. A read through a kept `meta`
   gives the metadata of the request that made the bucket.
7. **Effects stay in each request.** `PublicSurface` adds `@:keep` for
   interface contracts and `LibraryProfile.retain` adds `@:keep` for library
   roots. Haxe drops metadata that was added to a kept class, so these loops
   must run for every declaration on every request, as today. They may read
   kept buckets.
8. **One key, one bucket.** When two buckets write the same key of a shared
   map (possible for source-position keys of macro-made declarations), the
   pass does a full capture in that request and reports it. The last writer
   in a cold build is the last declaration in Haxe's order, not the last
   bucket that was made.
9. **A capture after dead-code elimination is never kept.**
   `PublicSurface.forClass` makes such a fallback for a class without a
   bucket. It belongs to that request only.
10. **Off by default**, behind the define of the incremental path, with its
    limits: TypeScript and TSX profile first, no `@:rtti` class, the default
    module check policy, a private server for one session.

## 5. What each pass keeps

| Pass | Kept between requests | Key | Dropped when | Probe coverage |
| --- | --- | --- | --- | --- |
| React audit | One plain record for each class: "audited with stamp S, no error". No typed value. | Class owner key. | Rules 2 to 4. | Needs no H2. Failed-request rows: a class with an error is never kept, because Haxe keeps no module of a failed request. Dependency rows: H1. |
| `SignatureCache`, text and flags | Literal-union text (`fieldTsTypes`, `anonFieldTsTypes`, `enumAbstractTsTypes`, `tsType` and `retTsType` of a signature) and the three flags of each argument (`opt`, `allowsNull`, `preservesUndefined`). | Owner key and field; source position; abstract key. | Rules 2 to 4. | Dependency and macro rows: the kept text of a reader is wrong after an edit, and the stamp test drops it. |
| `SignatureCache`, typed values | `sourceType` of each argument and return, `fieldSourceTypes`, `anonFieldSourceTypes`, `typedefSourceTypes`, `enumConstructorSourceTypes`, `localSourceTypes`, `directEnumLocalSourceTypes`. | Owner key and field; source position; typedef key; enum constructor key; `TVar.id`. | Rules 2 to 4. | Checks 1 to 3 for field, argument, typedef and enum-constructor types. Check 4 for local ids. |
| `PublicSurface` | One record for each class, interface and typedef: for each public member its type, kind, parameters, overloads, typed body, a copy of its metadata, position and documentation; the superclass and interface uses; the alias type. | Declaration owner key. | Rules 2 to 4; rule 9. | Checks 1 to 3 for member types, parameters, superclass, interfaces and typedef bodies; check 2 for typed bodies. |

`SignatureCache.declarationAnswers` stays request-local. It holds answers for
declarations of any module, and it is cheap to fill for the modules that are
captured.

The shared maps can stay flat, as today. Each bucket lists the keys that it
wrote, so that dropping a bucket removes exactly its entries.

`localSourceTypes` can keep `TVar.id` as its key. The probe shows the three
facts that it needs: the ids of a kept declaration are the same in every
request at the stages where generation reads them; a new id is above every
earlier id; and no id belongs to two declarations, also after an inline call
copies a body into another class.

What changes in the result: for a kept declaration the passes now hold the
capture of the request that typed it. That is the body before Haxe changed
it, the same view as in a cold build. Today a warm request captures the
changed body. The row "the first `-D` values again" shows the size of that
difference in the fixture: a capture of the kept declarations reads 585 local
variables, where the first capture read 647 (615 and 677 with Genes). So the
reuse can move warm output toward cold output; it cannot be checked against
today's warm output byte for byte.

Order of work: the React audit first, because it keeps no typed value; then
`SignatureCache`; then `PublicSurface`.

## 6. Fallback: keep only text

If the review does not accept kept typed values, keep only the two rows above
that hold no compiler object: the React audit record and the `SignatureCache`
text and flags. Every typed value is captured again on each request.

- It needs rules 1 to 5 and H1, but not H2 and not rule 6.
- It saves less. The walk of every class, the copies of the field lists and
  bodies, the enum-abstract walk of each type and all of `PublicSurface`
  stay. After step 1 of `genes-d5uv` the literal-union text is already asked
  only where an enum abstract was found, so the remaining gain is small. This
  note did not measure it.

## 7. Proof plan for the implementation

1. `yarn test:compiler-server:kept-types` stays green. It is the proof of H2
   and of rule 2 on each supported Haxe version.
2. A compare mode before any skip: with the define on, each pass still
   captures every declaration, and compares each kept bucket with the new
   capture after generation. It reports differences and skips nothing. This
   is check 3 of the probe inside Genes, on real applications.
3. `yarn test:compiler-server` with the reuse on: warm output stays equal to
   cold output byte for byte, including the edit, delete and restore, profile
   and failure cases.
4. The warm no-edit cost of the three passes, before and after, on the scale
   fixture and on one real application (acceptance criterion 3 of the task).
5. The same change updates the state-owner ledger of `docs/ARCHITECTURE.md`
   and the rule of `src/genes/AGENTS.md` that typed compiler objects are not
   kept between requests. Both must name the stamp rule as the explicit
   rebuild rule.

## 8. Limits and open questions

- The probe is evidence for one fixture on Haxe 4.3.7. It was not run on the
  Haxe 5 preview lane. Haxe 5 stores cached modules in another form; H2 must
  be proved again there before the reuse is on for it.
- The probe does not run inside the full `yarn test:compiler-server` matrix
  and has no CI job or routing-manifest entry yet.
- Not in the fixture: a type that a macro defines (`Context.defineType`), a
  `@:genericBuild` type, an edit of a macro source file during the session,
  and a module that Haxe first types during generation. Rule 2 decides for
  each declaration object, so no case-specific rule is expected, but none of
  these was run.
- A request of another client on the same server (an editor's display
  request, a build without Genes) can type a class without a stamp. That
  class then counts as typed again on every request (table, last row). The
  design assumes a private server for one session.
- H1 is assumed, not proved here. The dependency and macro rows are examples
  of it. The incremental-generation proof owns the full edit list.
- A non-default module check policy is not covered. With `Retype`, Haxe types
  a module again in place and restores its saved metadata, so the stamp
  stays.
- The memo `declarationAnswers` is filled in another order when only some
  modules are captured. Its answers are exact except at the depth limit of 64
  levels (`SignatureCache.hx`, the comment of `declarationAnswers`). The
  implementation needs the test of that limit in both orders.
- Not verified here: `@:keep` that a pass adds in the request that types a
  class is saved with the class. If the reason for it disappears later
  without a new typing of that class, a warm build keeps a field that a cold
  build removes. That would be a difference of today's code, not of the
  reuse.
- Open question for the compiler-server fixture: its README says that two
  projects with different private `-D` values share the `@:persistent` macro
  state. The probe saw that state start again on each change of a `-D` value
  (request counter back to 1), in both directions. The cause was not
  examined. If it is general, the two-project case does not test what the
  README says.
- Open question: the session key of the incremental-generation design must
  cover defines that an init macro sets. The probe's `definesDigest` reads
  `Context.getDefines()` in the after-typing callback and saw the change.

## 9. Recommendation

**Go**: keep typed values, under the rules of section 4 and the proof plan of
section 7, starting with the React audit. Keep the text-only variant of
section 6 as the fallback if the review rejects kept typed values or if the
compare mode finds a difference on a real application.

## 10. Slice 1: what is implemented

The design review of this note required a stricter keep rule than section 4,
rule 2. Slice 1 implements that rule and uses it for the pass that keeps no
typed value, the React audit. Everything is off unless the request has
`-D genes.dev_incremental=<descriptor path>`.

Owners (all in `src/genes/incremental`, see their comments for the exact
contracts):

- `IncrementalRequest` reads the define and the descriptor and says whether
  the request is eligible: Haxe 4.3.7, no display request, the TypeScript or
  TSX profile, no `@:rtti` class.
- `GenerationChangeSet` stamps each declaration with
  `@:genes.typedEpoch(nonce, N, key)`, computes the session key once in the
  first after-typing callback, and owns the keep rule.
- `KeptRecords` holds the plain records of each pass: the stamp, the member
  list of a class, and the request that wrote the record.
- `AfterTypingPasses.run`, the callback of the three passes, calls the
  change set first, so every stamp exists before the first pass.
  `ModuleDirectivePlan` and `TypedModuleInventory` keep callbacks of their
  own, as before. Haxe ends a callback at its first `Context.error` and
  still runs the next one, so one shared callback would hide an error of the
  module-directive capture behind an error of a pass.

The keep rule has six conditions. This slice enforces five from plain text:

| Condition | Where | Rejects |
| --- | --- | --- |
| 1. The request is eligible. | `IncrementalRequest` | Other Haxe versions, display requests, `@:rtti` programs. No stamp is added and no record is read or written. |
| 2. The session key is the same. | `GenerationChangeSet` | Other defines (also one that an init macro sets), another program digest from the session, other class paths, an edited Genes source file, and a new metadata epoch: a macro changed the metadata of a module that Haxe did not type again (`compareMetadata`, genes-f8vc.9.27). Every record is dropped. |
| 3. The stamp names this declaration. | `GenerationChangeSet` | A type that a macro defined with the metadata of another class (probe row E2). |
| 4. The stamp equals the stamp of the record, and the same pass wrote the record. | `GenerationChangeSet.keep`, `KeptRecords` | A declaration that Haxe typed again; a declaration of another Haxe cache. |
| 5. The record's typed values address the same declaration object. | Not in `src/genes`. | See below. |
| 6. For a class, the member list is the same. | `GenerationChangeSet.keep` | The first use of a `@:generic` method from another module (probe row E1). |

Condition 5 needs a kept reference to the declaration: the test writes one
metadata entry through the old reference and reads it through the new one. A
record of this slice is plain text, so it has nothing to test and nothing
that can address a wrong object. The probe runs the test on its own kept
values in every request (125 tests took about 3.7 ms on a loaded host). A
pass that will keep typed values must hold such a reference and run the test
before it reads them. That is also the point where the rule "never persist
typed compiler objects" must change; this slice does not change it.

A case that five conditions cannot reject: a macro defines a type again with
the same key and with the stamp that its own earlier object carried, and the
member list is equal. The record of the earlier object would then be kept. A
macro can do this only when it stores the metadata of its typed result
between requests. The emitted files of each module would not differ, but
the build as a whole can: an audit diagnostic is fatal, so a cold build
refuses to publish the tree, and the warm build with the wrongly kept record
publishes it. Any wrongly kept record has that effect, whatever its cause:
a missed fatal diagnostic, and so a published tree that a cold build does
not publish. The `compare` mode exists to find such a record. The
same-object condition stays unenforced in this slice; whether a later slice
holds a declaration reference for it is an owner decision.

The React audit (`genes.react.ReactDiagnosticsMacro`) writes one record for a
class only after `auditMembers` returned `Clean` in this request. The
descriptor field `afterTyping` selects what a kept record does:

- `measure` (default): every class is audited; the decisions are counted.
- `reuse`: the audit of a class with a kept record is skipped.
- `compare`: every class is audited; when a class with a kept record fails,
  Genes reports `GENES-INCREMENTAL-AUDIT-001` before the audit diagnostic.

Each request writes `<descriptor>.after-typing.json`: the declarations, the
ones typed again, the records that passed the keep rule, the rejects by
reason, and the time of the stamps, the session key, the member lists and
the decisions. `passTimes` gives the time of each pass (`publicSurface`,
`signatureCache`, `reactAudit`), for its class function and its declaration
function.

Proof: `yarn test:compiler-server:after-typing` (see
`tests/compiler-server/README.md`), and rows E1 to E3 of
`yarn test:compiler-server:kept-types`. Conditions 3 and 4 reject the same
records in a real request sequence: every input that gives a kept
declaration another stamp than its record also changes the session key,
which drops the record first. `tests/compiler-server/probes/KeepRuleProbe.hx`
therefore proves each condition on its own, with made-up inputs.

The report is evidence, not output: when its file cannot be written, the
request gets the warning `GENES-INCREMENTAL-REPORT-001` and goes on.

Not supported, by contract: the `Retype` and `NoCheckDependencies` module
check policies, and a server that other clients share. With `Retype` Haxe
types a module again in place; probe row E3 asserts that no stamp shows it.
The new body then has new local ids, which the compare mode of slice 2
counts as explained differences (section 11): this contract, not the
compare mode, covers that case.

One owner with the generation shadow. The byte-stability shadow of
incremental generation (`IncrementalShadow`, `GenerationCache`; selected with
the descriptor field `"generation": "measure"` or `"compare"`; compare needs
`"afterTyping": "reuse"`) reads the same three things as
the passes and owns none of them: the request mode of `IncrementalRequest`,
and the stamps and the session key of `GenerationChangeSet`. The change set
also gives it the epoch list of each module (its sorted
`declaration key@stamp` entries) and the modules typed again. A module
with an empty epoch list is never clean. The session key holds the output
file name and the way from the output folder to the project root (not the
absolute path, which changes with each candidate folder of a session),
because a source map names its sources relative to the map, and the name
and a digest of the content of
each embedded resource, because `haxe.Resource` prints them and a changed
resource file makes Haxe type no module again. `yarn test:compiler-server:shadow` is its
gate.

Not in this slice: `SignatureCache` and `PublicSurface` still read every
class on every request (section 11 changes that for `SignatureCache` and
section 13 for `PublicSurface`). A changed argument list drops the records
but does not ask for a compiler restart. Records of classes that left the
program have no age limit.

## 11. Slice 2: the kept buckets of `SignatureCache`

The owner decided on 2026-11-15 that slice 2 may change the rule "never
persist typed compiler objects", narrowly: typed values are kept only in one
shared container, under the keep rule. `src/genes/AGENTS.md` and the
state-owner ledger of `docs/ARCHITECTURE.md` have the new text.

### What is kept

`SignatureCache` reads each declaration into a list of facts
(`genes.ts.SignatureFact`). One fact is one entry of one map, for example
"the field `app.View::I:phase` has the literal spelling `"a" | "b"`" or "the
local variable 7539 has the declared type `Phase`". The list is the bucket
of that declaration. `genes.incremental.KeptBuckets` holds, for each
declaration key, the bucket and the declaration reference that Haxe gave in
the request that made the bucket. `KeptRecords` holds the stamp and the
member list beside it.

The maps that the generator reads are a result of each request, as the
review required (change 7). A request starts with empty maps. It reads the
declarations in Haxe's order, classes first, as before. For each declaration
it either captures the facts or puts the facts of the kept bucket back
(`SignatureFacts.put` in both cases). So a later fact replaces an earlier
fact with the same key exactly as in a capture of everything. A bucket of a
declaration that is not in the request is not put back; it stays for 8
requests and is then removed (`KeptBuckets.ABSENT_REQUEST_LIMIT`).

`SignatureCache.declarationAnswers` stays request-local.

### The keep rule, all six conditions

A bucket is put back only when `KeptBuckets.kept` returns it:

| Condition | Rejects, as the report names it |
| --- | --- |
| 1. The request is eligible. | Nothing is read or written. |
| 2. The session key is the same. | Every bucket is dropped. |
| 3. The stamp names this declaration. | `typedAgain`, `stampNamesOtherDeclaration` |
| 4. The stamp equals the stamp of the bucket. | `stampDiffers`, `noRecord` |
| 5. The same-object test passes. | `otherObject` |
| 6. For a class, the member list is the same. | `membersChanged` |

The same-object test (`GenerationChangeSet.sameObject`) adds one metadata
entry through the kept declaration reference, looks for it through the
reference of this request, and removes it through the copy that added it.
It runs only when conditions 3 and 4 hold, so it never writes to a
declaration that Haxe typed again. It is the only write through a kept
value.

The gate has one request in which only this test rejects a bucket: the
build macro of `kepttypes.Twinner` defines `kepttypes.Twin` again with the
stamp of the earlier `Twin`, the same member list and another field type.
That is the case that section 10 calls "a case that five conditions cannot
reject". The plain record of the React audit has no same-object test (owner
decision) and is kept for that class.

### The depth limit of the enum-abstract walk

The answers of `declarationAnswers` are filled in the order of the
captures. With reuse on, an edited declaration is captured when the answers
of the kept declarations are not there. That changes no result while every
walk stays inside the limit of 64 levels, because each stored answer is then
a fact of its declaration. A walk that reaches the limit can answer
differently (section 8). So:

- a capture that reached the limit writes no bucket;
- when such a capture happens in a request that put buckets back, the
  request drops its facts and captures every declaration again, in the order
  of a request without reuse. The report says so (`fullWork`).

A program with such a type gets no saving from `SignatureCache` buckets. It
gets the same output as with reuse off.

### The three modes

- `measure` (default): every declaration is captured. The keep rule is
  decided and counted. A bucket is written only for a declaration without a
  kept bucket, so a kept bucket stays the read of the request that made it.
- `reuse`: a declaration with a kept bucket is not read.
- `compare`: every declaration is captured and the output uses that capture,
  as in `measure`. A second set of maps holds what `reuse` would answer. For
  each question of the generator (once for each key) both answers are
  compared; two types are equal when Haxe prints the same text for them. A
  difference is a failure: it goes to `compareFailures` of the report and
  the request gets the warning `GENES-INCREMENTAL-COMPARE-001`.

One kind of difference has a known cause and is counted as explained, not as
a failure. All three conditions must hold (`SignatureComparison.locals`):

- the question is about a local variable;
- the kept answer is `none` and the new capture has an answer;
- the kept bucket of the declaration that owns the local is a first read:
  it was made in the earlier request that typed the declaration.

Haxe changes the typed bodies after the after-typing callbacks (section 3,
"a new read after typing differs between requests"). The first read is the
body before that change, the same read as a build in a new compiler process.
The new capture of a later request reads the changed body, which can have
more locals. Example (gate lane `explained`): with an inline constructor,
`final phases = new Phases([Draft, Done])` becomes the local
`phases_all: Array<Phase>`. Every other shape is a failure: kept `T1` and
new `T2`, a kept answer with no new answer, and any difference for a bucket
that is not a first read. `KeepRuleProbe` checks each shape directly.

An explained difference is not a stale bucket. Before `genes-f8vc.15`, it
showed a difference between a warm build and a cold build when Haxe's
`Filters.inline_constructors` synthesized post-typing locals (`phases_all` in
`Looper`) after `onAfterTyping`. `SignatureCache.onGenerateTypes` now captures
those post-filter locals in `Context.onGenerate(..., true)` (before save and
DCE) and stores them into both the request's facts and the written bucket, so
cold, `plain`, `measure`, `reuse`, and `compare` all emit `("done" | "draft")[]`
byte for byte with zero explained differences on `Looper`. `KeepRuleProbe`
continues to prove the `SignatureComparison` explained-difference rules
directly.

The `Retype` module check policy also gives this shape: Haxe types a module
again in the same class object, the stamp stays, and the new body has new
local ids. The new ids have no kept answer, so compare counts them as
explained. That case is carried by the contract "`Retype` is unsupported"
(section 10), not by the compare mode.

A bucket is not always the first read. After a changed session key, or for a
declaration whose bucket was removed, the new bucket is made from the
declaration that Haxe already saved. It then holds what a request with reuse
off reads for that declaration in every later request.

### Requests that fail: the commit step

A request that fails can still run the after-typing callbacks: a type error
is reported, typing goes on, and the passes run before Haxe stops. Haxe
then keeps no module of that request. For a declaration that the failed
request typed, the next request types it again, and the bucket is rejected
(`typedAgain`). That is not true for every bucket.

Case F2 (gate lane `late-facts`): `PhaseMaker` uses `GenericOwner.make`
with `Phase` for the first time, in a request with a type error in `Lone`.
Haxe adds the member `make_kepttypes_Phase` to `GenericOwner` without typing
the class again, and the pass writes a new bucket for `GenericOwner`
(`membersChanged`). In the repaired request Haxe makes the member again,
with new local ids, and `GenericOwner` keeps its stamp and member list.
Without a commit step, `reuse` kept the bucket of the failed request and
printed `string[]` for the local `list` of `make_kepttypes_Phase`; the cold
build prints `("done" | "draft")[]`. `compare` reported one failure.

So `KeptRecords` has a commit step. `write` puts the key on a pending list
when the record changes (always for a bucket of `KeptBuckets`, because the
bucket holds values of this request). An `onAfterGenerate` callback of the
request empties the list. At the start of the next request, each key that is
still pending belongs to a request that did not reach the end of
generation: its record is removed, and `KeptBuckets.kept` then rejects the
bucket (`noRecord`) and removes it. The report counts these records as
`uncommitted`. An unchanged record of the React audit, which `measure`
writes again for each kept class, does not wait for the commit, so a failed
request does not make the next request audit every class.

### Proof

`yarn test:compiler-server:after-typing` (see
`tests/compiler-server/README.md`): every warm tree equals the cold tree in
`plain`, `measure`, `reuse` and `compare`, over the edit lists of project A
and of `templates/kept-types`, from a new server and after changed session
keys. In each request with no edit, the kept buckets, the same-object tests,
the skipped captures (`reuse`) and the compared answers (`compare`) are
above 0. The compare failures are 0. The buckets of `GenericOwner` (E1,
member list), `Clone` (E2, copied stamp) and `Twin` (another object) are
rejected. The lane `explained` reaches the explained differences; the lane
`late-facts` has the cases F2 (the commit step) and F1 (open types, below).
Mutation checks by hand (`tests/compiler-server/README.md`): without the
commit step, F2 fails in `reuse` and `compare`; with the old, broad
explained class, `KeepRuleProbe` fails on "kept T1, new T2".

### Body metadata

Stage 3 replay (genes-ts #244 to #249) reuses the stored output of a module
that Haxe did not type again. A macro can still write metadata after typing,
in every request, and the printed TypeScript follows it. Four review rounds
each found one more such path. They are one family, and the macro API of
Haxe 4.3.7 bounds it: metadata has exactly four kinds of holder
(`ClassField`, `EnumField`, `BaseType` and `TVar`), and the only other
writer after typing is `BaseType.exclude()`. `CleanRuleProbe` checks that
list against the running Haxe, so a new holder fails there first.

Each holder has one check (genes-f8vc.9.27):

| Holder | Example | Check |
| --- | --- | --- |
| A declaration, its fields, constructors, enum constructors, the type parameters that it declares, and the structures of its declared types, also one that dead-code elimination removed | `@:ts.type` on a removed class (M2a), `@:value` on a removed static of an enum abstract (M2b) | `GenerationChangeSet.compareMetadata` before the passes after typing, and the fingerprints after dead-code elimination (#249). Both read every such holder, whichever printer reads it. |
| The type parameters that a local function declares (`TVar.extra`) | `@:ts.type("string")` on `lv` in `function inner<L:{lv: Int}>(x: L)` (S3) | Recorded answer `bodyParams` |
| The structures of the declared type of a local variable or argument | `@:ts.type("string")` on `bv` in `var box: Null<{bv: Int}>` | Recorded answer `bodyType` |
| The extern flag | `exclude()` on an enum | Fingerprints and the target facts of the stored walk (S2) |
| The metadata of a local variable itself (`TVar.meta`) | `@:ts.type("string")` on the argument `v` of `consume(v: {cq: Int})`, or a macro-added `@:ts.type`/`@:genes.type` on a local that guards conditional-initializer, boundary-elision, or type-narrowing analysis (`TsModuleEmitter.emitVar`, `TsBoundaryPlan.hasDirectUnknownTsType`, `TsNarrowingPlan`) | Not checked by a rule: limit below; the rolling replay audit finds it by bytes when it prints the module again (section 12, the `L3` shadow rows) |

How the recorded answers work, with the same mechanism as the feature
flags and the facts of anonymous-structure fields:

1. With `-D genes.dev_incremental`, `SignatureCache` keeps two more facts
   for each local variable and argument of each captured body (the
   constructor, each field, and the class initializer `__init__`), in the
   bucket of its class: the type parameters of a local function
   (`LocalTypeParameters`), and a declared type that holds an anonymous
   structure (`LocalDeclaredType`, `ModuleFingerprint.holdsStructure`).
   The kept values are references, so they show metadata as it is in the
   request that reads them.
2. Generation code reads these holders through one accessor each:
   `SignatureCache.localTypeParameters` (the only reader of `TVar.extra`;
   `CleanRuleProbe` fails on any other) and
   `SignatureCache.localDeclaredType` (the dependency walk visits every
   local variable and argument of every body that a module prints). While
   the shadow records, each records the metadata text of the kept holder
   as an answer of the module whose clock runs: key `<class>#<variable
   id>`, text `ModuleFingerprint.constraintText` or `anonymousText`.
3. `IncrementalShadow.planReplay` asks each recorded answer again before the
   first module is printed (`SignatureCache.factAnswer`) and generates in
   full when one differs. A local function without a kept holder records
   `GenerationCache.UNKNOWN_ANSWER`; rule 11 of `GenerationCache` keeps that
   module out of the clean set, so it is printed in each request, while
   every other clean module can still be replayed.

A module request (G3) prints the requested module from its new typed
bodies, so it does not compare these answers.

Limits:

- `TVar.meta`. Haxe 4.3.7 gives the metadata of a local variable only as a
  copy, made when a typed body is decoded (`ClassField.expr()`). A check
  would have to decode every body of every clean module in each request,
  which costs about as much as the walk that replay saves. The printers and
  planners read it only for `@:ts.type` and `@:genes.type` overrides
  (`TsModuleEmitter`, `TsBoundaryPlan`, `TsNarrowingPlan`, and
  `DefinitionEmitter`); the
  dependency walk reads it for every local and argument. The review of genes-ts #258 reproduced a
  stale replay with `@:ts.type("string")` written on such an argument after
  typing, and found no real writer: the after-typing callbacks of Caffeine
  write no metadata. The readers are listed in `CleanRuleProbe`; a new
  reader fails it. The rolling replay audit of section 12 is the runtime
  net for this case: the `L3` rows of the shadow gate write such metadata
  on `inc.ArgMeta.show` and require the audit to find it.
- A structure that only the type of an expression names, for example an
  object literal that Genes prints as an inferred type argument, and a
  local variable that Haxe makes after the capture (a loop temporary).
  Neither has a kept holder. A temporary usually holds a structure that a
  kept holder also reaches.
- A macro that stops writing body metadata that it wrote in an earlier
  request. Haxe keeps that metadata on a module that it does not type
  again, so a warm build without replay then differs from a cold build too
  (G0). Checked once on the fixture: after the mark of `box` was removed
  from `inc.Leaf2`, the plain warm tree still printed `bv: string`, and the
  cold tree `bv: number`. The replay does not make that worse; no row of the
  gate takes a mark away.

Proof: four rows of `yarn test:compiler-server:shadow` (module
`inc.BodyMeta`, macro `inc.BodyMetaMacro`) are red on genes-ts eee0d60d in
`reuse` (the tree of `inc/BodyMeta.tsx` differs from cold) and fall back to a
full generation with this check; the request after them replays every clean
module again. Without the record in `localTypeParameters` or in
`localDeclaredType`, the rows of that holder are red again. Two more rows
cover class initializers (review of genes-ts #258). Before their holders
were kept, a mark on a structure of a local's type in the initializer of
`inc.BodyInit` replayed stale text, and the local generic function in the
initializer of `inc.BodyInitGeneric` made every request with a cache
generate in full.

### Limits

- The compare mode cannot show the effect of the capture order on
  `declarationAnswers`: it captures every declaration. The depth-limit rule
  above closes that case by construction, and the `reuse` trees are compared
  with cold.
- Two types are compared by the text that Haxe prints. Two different types
  with the same text would count as equal.
- The session, not Genes, must restart the compiler after a changed argument
  list or class path. Genes drops the buckets.
- Slice 2 left `PublicSurface` without kept buckets (reading public members
  on every request while skipping lazy `PublicMember.expr` bodies since
  genes-gz0l); Section 13 adds `KeptBuckets<PublicSurface>` and removes the
  per-class `ref.get()` scan in `visitDeclarations`. `keptBodyReads` in the
  report counts the bodies that the walk still copies from kept classes.
- Case F1, open types (`genes-f8vc.15`): when a module declares fields with
  unbound monomorphs (`static var items = [];`, `static var cache = [];`,
  `function keep(value)`), `WarmMonomorphGuard` records that file when it first
  observes `TMono(null)` after typing and invalidates it before typing on a
  later warm full request whenever typing-relevant CLI args or a referencing
  consumer changes (leaving no-edit and unrelated edits untouched). Every warm
  mode (`plain`, `measure`, `reuse`, `compare`) matches cold byte for byte both
  when `HolderUser` binds `Holder` and when it later removes those calls.
  Remaining upstream Haxe server limit: if an open-monomorph module is *already*
  bound by another module on the server's very first request (so `TMono(null)`
  is never observed), or if a typing-time expression macro mutates another
  cached module's `ClassField.meta` (`probe-meta`), Haxe 4.3.7 does not expose
  that dependency to macros.
- The commit step runs in an `onAfterGenerate` callback that is registered
  at the start of the incremental path of the request. A failure in an
  `onAfterGenerate` callback that runs after it is not seen.
- Not measured on a real application in this change.

## 12. The runtime net under generation reuse (genes-f8vc.9.23)

Generation reuse (`"generation": "reuse"`, Stage 3) needs `"afterTyping":
"reuse"`, so the kept buckets of section 11 and the clean rules of
`GenerationCache` decide together which output is still right. Reviews found
holes in such rules more than once: import-cycle answers and position-keyed
`SignatureCache` facts (review of genes-ts #244), and metadata that only a
typed body holds (limit L3, for example `@:ts.type` that an after-typing
macro writes on the local variable of a method argument). Two runtime checks
catch a stale result by comparing bytes:

- **The rolling replay audit** (in Genes, `IncrementalShadow.auditModule`,
  `ReplayAudit`). After a reuse request has committed its tree, and before
  the request returns, Genes prints `audit.modules` of the modules that it
  replayed (default 2) once more into a scratch transaction and compares
  files, maps, print warnings, added features and public entries with the
  stored entry. The module that waited longest since its last audit goes
  first; a seed orders equal waits; the ages stay when the cache is dropped,
  so the rotation goes on. A difference warns
  `[GENES-INCREMENTAL-AUDIT-001]`, writes it to the `audit` part of the
  generation report, and drops the generation cache, so the stale entry is
  evicted and the next request generates in full. Before this check,
  `storeCache` kept the entry of a replayed module, so a stale module stayed
  stale until Haxe typed it again. A development session does not publish a
  candidate with an audit difference; it builds the revision again at once.
- **The cold build** (in the development session,
  `GenerationReuseOptions.coldCheckEvery`, default every 20 accepted
  generations, after `coldCheckIdleMs` of idle time, default 5 s). The
  session builds the accepted revision in a new Haxe process, with no cache,
  and compares that tree with the published one. An edit cancels it, also
  one that only a reconciliation of the inputs finds. A difference starts a
  new server and builds the revision again.

Limit, and why both checks exist: the audit prints a module with the facts
of the same request, so a stale fact that the request itself took from the
cache appears in both prints, and the audit cannot see it. That covers the
final member lists and the module set that the walk with stored edges made
(slice S2), the stored runtime requests that answer import-cycle questions,
the kept buckets of the passes after typing, and the Haxe cache. Example
(review of genes-ts #259): with `checkStoredTarget` switched off, the row
"after-typing macro makes an enum extern after the Genes passes" published a
stale `inc/ExclHintUser.tsx` and `inc/ExclOwner.tsx`; the audit reported
only `inc.ExclHintUser`, because `inc.ExclOwner` printed the extern enum
again from the stored member list. Only the cold build sees this class of
defect, so a session with `coldCheckEvery: 0` leaves it unchecked. The audit
runs on every request and costs about the print of two modules;
`tests/compiler-server/README.md` ("Rolling replay audit and cold build")
has the gates and the measured cost.

## 13. Slice 3: the kept buckets of `PublicSurface`

`PublicSurface` keeps one `PublicSurface` value per class, interface, and
typedef inside `genes.incremental.KeptBuckets` under the pass name
`publicSurface`, using the same six-condition keep rule and commit step as
`SignatureCache` (section 11).

- **Request-local map, single persistent owner**: `PublicSurface.surfaces` is
  an ordinary static cleared at every compilation (`install()`, which is
  idempotent if `Generator.use()` runs more than once in one compilation).
  Only `keptBuckets: Null<KeptBuckets<PublicSurface>>` is `@:persistent`.
  Post-DCE fallbacks in `forClass` and `forTypedef` write only to `surfaces`,
  never to `keptBuckets` (rule 9). `PublicMember.expr` remains a lazy cache
  that TypeScript incremental consumers never read (classic `.d.ts` is
  excluded from `-D genes.dev_incremental`).
- **Three modes**:
  - `reuse`: kept classes, interfaces, and typedefs replay their stored
    `PublicSurface` directly into `surfaces` by `ownerKey`, without reading
    class fields or calling `ref.get()` on kept typedefs.
  - `measure`: always captures fresh; writes a bucket only on a reject,
    preserving the first-read bucket.
  - `compare`: captures fresh and feeds `PublicSurfaceComparison` with the
    surface that `reuse` would supply; every `forClass` and `forTypedef`
    lookup compares structural surface facts (excluding lazy `PublicMember.expr`,
    and using `ModuleFingerprint.metaText(..., true)` so pre-DCE `@:keep`
    additions are ignored) and reports any mismatch via
    `[GENES-INCREMENTAL-COMPARE-001]` and `compareFailures`. If a later
    after-typing wave disables the incremental path
    (`IncrementalRequest.descriptor() == null`, e.g., `@:rtti`), `comparison`
    is cleared and `endRequest()` is skipped so no false mismatches or bucket
    aging occur.
- **Rule 7 (`@:keep` effects stay in every request) without redundant copies**:
  `LibraryProfile.retain` and `retainInterfaceContract` still run in every
  request on fresh request-local `ClassType` copies. On non-module requests,
  `captureAfterTyping` records only concrete classes with at least one
  implemented interface (`pendingInterfaceRetain`), so the declaration
  callback no longer calls `ref.get()` on every `TClassDecl` in the program
  just to skip the ~95% of classes that implement no interface. `ownershipFor`
  also reuses already-read `statics` (in both `PublicSurface` and
  `Module.fieldsOf`) and skips scanning when a `KAbstractImpl` property has no
  `AccCall` accessor.
- **Module requests**: `ModuleRequest.skipsClassPass` skips `publicSurface`
  for kept classes outside the requested module and its parents, so
  `PublicSurface` skips `buckets().endRequest()` during module requests so
  those buckets do not age out across module-request chains.

Proof: `yarn test:compiler-server:after-typing` checks `publicSurface` kept
buckets, skipped captures, same-object tests, uncommitted drops (case F2),
zero compare failures, `KeepRuleProbe` (`PublicSurfaceComparison` cases), and
byte-identical cold/warm parity — including uncalled `Named.tag()` on
`Untouched implements Named` under `-dce full`, which fails warm parity if
Rule 7 stops re-applying `@:keep` on kept classes.

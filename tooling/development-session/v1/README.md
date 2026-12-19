# Development-session protocol v1

This protocol describes the long-lived unit that turns changing Haxe inputs
into a complete, validated, public Genes output tree. It exists so a command,
framework adapter, human, or AI agent can observe the same lifecycle without
rebuilding process, watcher, and publication rules from terminal text.

`createGenesDevelopmentSession` now implements this contract by composing the
repository's existing HXML inventory, reconciled watcher, serialized loop,
owned Haxe server, and recoverable artifact publisher. The protocol remains
framework-neutral: the implementation does not run Vite, Next.js, Electron,
Expo, WordPress, a browser, or any other application service.

## Who should read what

If you are new to the tooling, read “The practical problem” and “States a host
presents” first. Those two sections explain the user-visible behavior without
requiring implementation knowledge.

If you are writing a host adapter or automation client, also read “Event and
ordering contract” and “Agent and automation use.” The event schema is your
machine interface; terminal sentences are not.

If you are implementing the session, read this entire file, then:

1. [`../../src/session/types.ts`](../../src/session/types.ts) for the public
   TypeScript surface;
2. [`vectors.json`](vectors.json) for required scenarios and outcomes;
3. [`../../src/session/runtime.ts`](../../src/session/runtime.ts) for the
   composition layer;
4. the existing HXML, watch, loop, Haxe-server, and artifact implementations
   named in [`../../README.md`](../../README.md).

The vectors are executable acceptance requirements. The focused runtime suite
drives every vector through the real state machine with controlled compiler,
watch, validator, and fault boundaries; they are not illustrative examples an
implementation may ignore.

## The practical problem

A simple development script often starts two unrelated watchers: one invokes
Haxe and another serves generated TypeScript. That arrangement can expose a
half-written tree, serve code that strict TypeScript would reject, start a
second compile while the first is active, or kill a compiler process it did
not create.

The session contract makes the safe order explicit:

```text
recover an interrupted publication
  -> resolve and freeze the exact Haxe invocation
  -> inventory that invocation's exact HXML and library argument closure
  -> register the Haxe input graph
  -> assign an input revision
  -> bind one private ordinary Haxe JS target and one private Genes target
  -> generate a complete private candidate
  -> ask the host to validate that candidate
  -> reject it if a newer build-requiring revision is already known
  -> publish all admitted files as one recoverable transaction
  -> announce an accepted generation
```

An **input revision** counts observed source/configuration states. An
**accepted generation** counts candidates that passed validation and became
the public tree. Failed or superseded revisions therefore do not consume a
generation number.

For example, revision 2 may fail strict TypeScript while generation 1 remains
public. After the developer repairs the source, revision 3 can become
generation 2.

A host may mark an extra input change as `rebuild: false` when that file cannot
affect generated output or validation. The session reports this informational
change and advances `newestRevision`, but it does not discard a valid compile
already in progress. This is why an accepted generation's `revision` may be
lower than `newestRevision` until another build-requiring change occurs.

An extra input uses `kind: "exact"` by default. Use `kind: "tree"` for a
directory whose descendant edits, additions, and removals affect the build.
This includes empty descendant directories, because a Haxe macro can inspect
folder structure. The session rejects a link before Haxe can read the tree.
It does not use globs or guess which parts of a larger directory are relevant.

A change to an extra input starts a new owned Haxe server with an empty
cache, because a macro may read the file without telling Haxe. A host marks
an input with `keepCache: true` when Haxe and its macros never read it, for
example a stylesheet that reaches Haxe only as a `prepareRevision`
companion. A change to that input keeps the server. "Read" includes reading
the bytes, checking that the file exists, listing its folder, and starting a
tool that does any of these. If a macro does read a `keepCache` input, later
builds keep the macro's old result, and the published output can differ from
a cold build until the session restarts; the session cannot detect this.
`keepCache` never covers a `.hx` file (Haxe always searches its working
directory as a class path), anything but a regular file (a directory or a
link), or a path that a host invalidation names and that no longer exists.

## States a host presents

- `opening`: recovery and input registration have not completed.
- `building`: one revision is generating, validating, or publishing.
- `blocked`: this session has no accepted generation yet and the latest
  attempt failed. Inspect `failure.recoverable`: a recoverable failure can be
  repaired in the same command, while a fatal failure also rejects
  `firstAccepted`.
- `ready`: the recorded accepted generation is public.
- `degraded`: a newer revision failed, but the recorded accepted generation
  remains public and usable.
- `closing`: the session is refusing new work and releasing owned resources.
- `closed`: cleanup completed. Calling `close()` again changes nothing.

`firstAccepted` deliberately stays pending after a recoverable initial error.
That lets one development command remain alive while the author fixes the
source. It rejects if a fatal startup failure or closure makes a first
generation impossible.

A host can also ask the session to check an existing generated application
before the first new build. This is useful when the host is replacing an older
publisher. Genes reads and checks its own output manifest. The first handoff
also requires the exact path, digest, size, and mode of every other generated
file. These facts must come from the older host's trusted ownership record.
Genes never discovers ownership by scanning a directory.

The normal host validator checks this live tree again. If all checks pass,
Genes records the existing tree without rewriting it and reports
`compilerMode: "external"`. `firstAccepted` then resolves immediately. A broken
first rebuild changes the session to `degraded`, but the checked old generation
stays public. Later starts can pass an empty existing-generation policy to
check the session's own saved record again.

This is an explicit opt-in. Without it, a new session still requires its own
successful build before `firstAccepted` resolves.

Here is the distinction a newcomer usually needs most:

| State | What the developer sees | Is a usable public generation available? |
| --- | --- | --- |
| `blocked` | No build is public; repair in place only when `failure.recoverable` is true | No |
| `ready` | The latest accepted generation is public | Yes |
| `degraded` | A newer attempt failed, so tooling kept the last good output | Yes |

“Degraded” is therefore a recovery feature. It does not mean that tooling
published the broken candidate.

## Event and ordering contract

Every event is a self-describing JSON record with protocol
`genes.tooling.development-session-event`, version `1`, a session-local
strictly increasing `sequence`, and an epoch-millisecond `at` value.

State changes update `session.state` first, then emit a `state` event. A
specific outcome event such as `failed` or `generation-accepted` follows it,
so a listener handling that outcome can already read the new state. An
accepted event is never emitted before the artifact transaction has committed.
`firstAccepted` resolves after that event is delivered.

Published file paths in events and file deltas are project-relative and use
`/` on every platform. An `inputs-changed` event uses the same form for project
inputs. An input in another declared HXML root uses the private logical form
`@external/<root-index>` for the root itself. A file below it uses
`@external/<root-index>/<path>`. Lists use UTF-8 byte order. They contain no
duplicates and do not overlap. Events never expose private candidate,
state, project, or external root paths. This includes host validation messages
and JSON keys that spell a path with either `/` or `\\`. A host should still
prefer useful logical paths in its diagnostics, because replacing a private
path can hide the location rather than explain it. The replacement
`<external-root-N>` identifies the declared root without exposing its local
folder.

One JSON-lines event can therefore be consumed directly by automation:

```json
{"protocol":"genes.tooling.development-session-event","version":1,"sequence":8,"at":1785520800000,"event":{"kind":"generation-accepted","accepted":{"generation":2,"revision":3,"acceptedAt":1785520800000,"manifestDigest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","compilerMode":"connected","files":{"created":[],"updated":["src-gen/index.tsx"],"deleted":[]},"entryChanged":true}}}
```

A host must ignore an event whose `kind` it does not know. Version 1 can
gain a kind that a host did not opt into; the session emits such a kind only
when the host asks for the feature that produces it.

A `compiler-lifecycle` event with `kind: "started"` reports a new owned Haxe
server. The development session's server takes requests on its standard
streams (`haxe --wait stdio`), so its endpoint is
`{"transport":"stdio","argument":"stdio"}`. A server with the loopback
transport of `OwnedHaxeWaitServer` reports `{"host","port","argument"}`. The
schema accepts both shapes. This widens version 1 without a new version: the
event kind and its meaning did not change. A host must not assume a port.

A `compiler-lifecycle` event with `kind: "transport-failed"` reports that the
pipe to the session's server broke without a stop request (`reason`), with
the first 64 bytes that broke the frame (`firstBytes`; for example a macro's
direct `Sys.stderr()` write). The session replaces the private paths that it
knows (project, state, candidates, declared external roots) before it cuts
the text to 64 bytes. `firstBytes` is no secret filter: other text that a
macro prints stays, the same exposure as compiler error text. A planned stop
(a new compatibility digest, a fresh cache, `close()`) is not reported.

When the pipe breaks during a build, the session builds the same revision on
a new server. After a second failure in a row it builds in a new Haxe process
for each request (`compilerMode: "direct"`). A break while the server is
idle starts no build; the next build replaces the server. A host that does
not know this kind ignores it.

A host that subscribes after `start()` (for example a browser server that
opens after `firstAccepted`) has not seen the first `generation-accepted`
event. It reads `inspect().accepted` after it subscribes, as for any late
subscriber. A host that shows candidate files before the strict check needs
this: without the accepted tree, it cannot tell which files of the first edit
changed, so it does not show that edit first. Every startup tree reaches the
host validator first, so the host can look up the accepted tree by its
`manifestDigest`.

A session with `generationReuse` (Genes replays the output of unchanged
modules) emits `output-check` events. `check: "replay-audit"` reports a
candidate whose Genes rolling replay audit found stale modules (`modules`
names them, `revision` is the input revision): the session never validates or
publishes that candidate and builds the same revision again at once.
`check: "cold-build"` reports the result of a cold build of an accepted
generation in a new Haxe process (`result` `equal`, `differs`, `cancelled` or
`failed`; `paths` lists up to 50 project-relative files that differ). After
a cold-build `differs`, the session builds the same revision again with a new
Haxe server, so the next `generation-accepted` event can name the revision of
the generation that the check found stale. A session without
`generationReuse` never emits this kind. The vector
`replay-audit-difference-is-never-published` is the executable contract of
the replay-audit case.

```json
{"protocol":"genes.tooling.development-session-event","version":1,"sequence":12,"at":1785520900000,"event":{"kind":"output-check","outputCheck":{"check":"cold-build","revision":5,"generation":5,"result":"differs","paths":["src-gen/inc/ArgMeta.tsx"]}}}
```

### Module previews (`modulePreview`)

A session with `modulePreview` (G3, genes-f8vc.14.3; it needs
`generationReuse`) shows the edited module before the program request ends.
It emits four event kinds that a session without the option never emits:

- `preview-generated` (`revision`, `module`, `files`): a module request
  published the files of one module, and Genes proved that the program
  request prints the same bytes. Each file has its project-relative public
  `path`, its `sha256` and its `sizeBytes`. The bytes stay in the session's
  memory; an in-process host reads them with `readPreviewFile(path)`. The
  public tree does not change.
- `preview-refused` (`revision`, `module` or null, `source`, `code`): this
  build shows no preview. `source: "genes"` gives a refusal code of
  `genes.incremental.ModuleRequest` (for example `public-shape-changed`);
  `source: "session"` gives one of `not-module-edit`, `several-modules`,
  `module-path-unknown`, `previews-stopped`, `reuse-off`,
  `server-unavailable`, `compile-failed` and `no-report` (see
  `SessionPreviewRefusalCode`). The edit is pending, and the state stays
  `building`, until the program request publishes it.
- `preview-confirmed` (`revision`, `module`, `generation`, `paths`), after
  the `generation-accepted` event of that generation: the accepted files
  have the previewed bytes.
- `preview-corrected` (`revision`, `module`, `generation`, `paths`,
  `cause`), after the `generation-accepted` event: the accepted generation
  has other bytes, or no file, at `paths`, so a host that showed the preview
  must show the accepted files there. `cause: "differs"`: no source change
  after the preview's revision lacks a proof (each later change was an
  admitted preview of another module), so the preview was a Genes defect;
  this also holds when the accepted generation changes a Genes file that no
  settled preview named (`paths` then lists it). The session counts it,
  keeps the evidence in its private state folder, and sends no further
  module request for that module. `cause: "newer-revision"`: a later edit
  changed the files (a change of the module's own file, or a change that
  reached a build without a preview).

A build caused by an input change gets at most one `preview-generated` or
`preview-refused` event, after its `build-started` event. It gets none when
a newer change arrives while its module request runs (a late preview: the
files may show older text). The first build and a repair build (an output
check) get none either. A preview that a newer preview of the same module
replaced gets no confirmation. A save in the quiet time after a preview
cancels that build's program request; the build then ends with no closing
event (no `candidate-generated`, no `candidate-superseded`), and the next
`build-started` follows.

When the program request after a preview fails, the session emits `failed`
as for any build, and the preview stays pending until the next accepted
generation confirms or corrects it. A host that showed it shows the failure
and keeps or hides the preview by its own rule.

The snapshot of such a session has `modulePreview`: `differences` (previews
that differed from the accepted result of their own revision) and
`stoppedModules` (sorted). A session without the option has no such field.

The session also starts no build for a save that leaves each changed `.hx`
file with the bytes that the last accepted program request read, while
generation reuse is active and the newest revision that needs a build is
accepted. Like a `rebuild: false` change, that save emits `inputs-changed`
and advances `newestRevision` only. After a failed build, such a save still
builds.

Why this is version 1 and not version 2: every addition is opt-in and
additive. A host that does not set `modulePreview` sees exactly the events
and snapshots of before. The rule above already lets version 1 gain a kind
that only a requested feature produces, as `output-check` did. No existing
field changes its meaning. A host that sets `modulePreview` asks for the new
kinds, so it knows them. The JSON schema gains the four kinds and the
optional snapshot field.

The vectors `module-preview-confirmed-at-acceptance`,
`module-preview-difference-stops-previews` and
`equal-content-starts-no-build` are the executable contract.

```json
{"protocol":"genes.tooling.development-session-event","version":1,"sequence":9,"at":1785520900000,"event":{"kind":"preview-generated","revision":2,"module":"ui.Button","files":[{"path":"src-gen/ui/Button.ts","sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","sizeBytes":412}]}}
```

The diagnostic inside a validation failure is host-owned JSON. Before it enters
an event, tooling removes private candidate, state, and project paths from
every string and object key. It otherwise preserves the host's values. The
host still decides which remaining application data is safe to send to a
browser.

### Request measures (`processCounters`)

A session with `processCounters: true` (genes-f8vc.14.33) reads the counters
of its owned Haxe server before and after each request that runs on it,
and emits `request-measured` (`revision`, `request`: `program` or `module`,
`module` or null, `process`). `process` has `instructions` (retired CPU
instructions, or null), `cpuMs` (user plus system CPU time, or null) and
`unavailable` (why `instructions` is null, else null). On macOS the counters
come from `proc_pid_rusage`; on a Node without `node:ffi` (Node 24) and on
Linux, `instructions` is null with the reason. A module
request's event comes before its `preview-generated` or `preview-refused`
event; a program request's event comes before its `candidate-generated`
event. Retired instructions repeat within a few percent on a loaded host,
where wall time does not, so a benchmark compares them. While generation
reuse is active (`generationReuse`), the session also asks Genes for its
request measure (`"requestMeasure": true` in the request descriptor), which
the Genes reports then carry. Without generation reuse the session still
emits `request-measured`, but Genes writes no report that could hold a
measure, so the session does not ask for one.

### Compiler output (`compilerOutput`)

A session never writes to the console, so without this option a host cannot
see the warnings of a build that succeeded. With `compilerOutput: true`, the
session emits `compiler-output` after each request that compiled and printed
something: `revision`, `request` (`program` or `module`), `module` or null,
`stderr` (Haxe's messages, such as warnings) and `stdout` (what macros print).
The host decides how to show the text. A failed request has its text in the
`failed` event, with or without this option.

```json
{"protocol":"genes.tooling.development-session-event","version":1,"sequence":5,"at":1785520900000,"event":{"kind":"compiler-output","revision":2,"request":"program","module":null,"stdout":"","stderr":"src/Main.hx:7: characters 5-11 : Warning : (WDeprecated) use run2\n"}}
```

The text is what Haxe printed for this one request, not a list of all current
warnings. A warm server keeps modules that did not change, and Haxe 4.3.7 then
treats two kinds of warnings differently:

- It repeats a `@:deprecated` warning in every build. A host that does not want
  to show it after each save must compare it with the previous text.
- It prints a warning of a macro (`Context.warning`) only when it types the
  module again. A later build without the warning does not mean that the
  problem is solved.

For the second reason the event comes right after the request, before
`candidate-generated`, also when the candidate is then refused or superseded.
With module previews, the module request can be the one that prints the
warning, or both requests of one revision print it. The cold build of
`generationReuse` sends no event.

Private paths are replaced as in a failure. Each text keeps its last 128,000
characters, without an incomplete first line. Like compiler error text, it is
no secret filter: other text that a macro prints stays.

## Private validation and last-good output

The host validates a complete private `ValidationTree`. For a TypeScript
application, the validator can expose candidate bytes at their eventual
logical paths through the TypeScript Compiler API. A rejection leaves the
public tree byte-for-byte unchanged.

Validation happens before publication. The artifact transaction still owns
failure-atomic publication and recovery. These are separate guarantees:

```text
Genes compiler transaction -> complete candidate
host admission             -> candidate is acceptable for this project
tooling transaction        -> admitted candidate replaces public output
```

Some generated Haxe declarations must exist before Haxe can check the authored
program. `prepareRevision` supports that narrow case. The host returns exact
file bytes plus the private class paths Haxe should see. Tooling, not the host,
writes them into the candidate and gives the request a digest that changes when
any prepared byte, path, mode, or public destination changes. The digest is a
request check; it does not restart an otherwise compatible owned Haxe server.

A macro can also create a small data value while Haxe checks the program. The
host declares each required value in `compilerData` before the session starts.
The declaration contains a logical ID and a maximum byte count, not a path.

During compilation, the macro calls
`genes.tooling.CompilerData.writeUtf8(id, content)` or `writeBytes(id, content)`.
The session gives the macro one private file for that ID. It rejects missing,
extra, linked, changed, duplicate, or oversized values before validation.

The validator receives each accepted value in `ValidationTree.compilerData`.
It can read the exact digest, size, and a fresh byte copy. The copy method is
valid only during that validation call. Compiler data stays private unless the
validator returns derived or identical bytes through `AdmissionResult.artifacts`.

A stopped update that used compiler data cannot replay its validation step.
The private value no longer exists after the stopped process. Before the
public update is committed, the next session rolls it back and starts a new
Haxe build. After commit, restart keeps the complete public result and finishes
only the leftover private cleanup.

See [Data that a Haxe macro returns to the host](../../README.md#data-that-a-haxe-macro-returns-to-the-host)
for complete Haxe and TypeScript examples.

A prepared file may include `publishPath`. Such files appear separately in
`ValidationTree.extraFiles` and join the same final update as the Genes-owned
files. After successful validation, `AdmissionResult.artifacts` may add a small
receipt or similar proof created by the validator. The accepted marker records
the exact source, path, digest, size, and mode of every extra file. The source
states whether preparation or validation created the file.

During restart recovery, validation must return every validator artifact saved
by the current marker format with the same path, bytes, size, and mode. A
missing artifact rejects the recovery. Preparation owns prepared files, so
validation does not return those files as artifacts.

The marker format has grown without changing the meaning of older saved files.
Version 2 did not list extra files. Version 3 listed them but did not record
whether preparation or validation produced each one. Version 4 records that
source. An older format cannot prove which newly returned validator files it
previously owned, so recovery checks only the facts that format saved. The next
successful normal build writes version 4 and uses the exact current rule.

Before replaying a saved update, the session reads the current HXML inputs and
registers the reconciled input watch around that read. It then checks every
saved public transition path and performs one final filesystem comparison. If a
generated path became authored source while the process was stopped—or while
startup was checking it—startup refuses before recovery restores, removes, or
replaces that file. When recovery validates an already complete result, it
repeats this input check after validation and before accepting the result. The
saved journal remains available after the ownership conflict is resolved.

Preparation errors use the stable session code `PREPARATION_REJECTED`.
`diagnostic.details` contains the exact host error after Genes removes private
project and candidate paths. Validation errors use the same shape with
`VALIDATION_REJECTED`. Hosts can show the specific reason without exposing a
private filesystem path from the developer machine.

The versioned examples include `supplemental-files-publish-and-delete`. It
proves that a prepared input and a validator receipt join generation 1, then a
later accepted generation updates the input and removes the receipt together.
The `publish-failure-rolls-back` example also carries both kinds of file and
proves that a failed update restores their earlier bytes along with the Genes
output. Host implementations should run these examples against their real
session adapter; checking the JSON shape alone is not enough.

An existing-generation handoff uses the same publication safety. All old Genes
files and other generated files are listed as unchanged. The only new public
file is the session's acceptance record. If writing that record stops partway,
the normal recovery code finishes or rolls back the small update. It never
recreates, deletes, or replaces the imported application files.

Keep a published generated Haxe source's private `relativePath` equal to its
`publishPath` when practical. This lets the generated source map name the
stable public companion path. Tooling reserves the candidate's `output`,
`admission`, `compiler-data`, `haxe-input`, `haxe-target`, and
`generation.json` names for its own work. It rejects prepared files that try
to use them.

The session also reserves the Haxe defines `genes.tooling.prepared` and
`genes.tooling.compiler-data`. A host must not add them to HXML. The session
computes the first value from prepared files and keeps the second request-local.
This prevents a caller from claiming stale input or choosing a write path.

An admitted candidate whose bytes are unchanged still advances the accepted
generation and revision, but reports an empty `FileDelta`. Hosts perform no
reload for that empty delta.

The outer accepted-generation marker binds the last admitted compiler
inventory and any prepared or validator-produced files. The session remembers
their exact file states, and the inventory includes the compiler ownership
manifest's raw digest, size, and mode. A later build refuses to publish over
any of those exact authorities when they changed outside the session. Unowned neighboring files are preserved;
an unowned file occupying a newly generated path is a collision, not something
the session adopts. Generated files are outputs—not a second editable source
tree.

The publication journal and accepted marker are keyed by project/public-root scope,
not by the caller's private `stateDirectory`. If a process crashes while using
`.genes/state-a` and restarts with `.genes/state-b`, the new process still finds
and resolves the one authoritative journal before inventory or compilation.
That scope uses the artifact protocol's portable path identity (NFC plus
case-folding), not the caller's path spelling. Case aliases therefore derive
one lifetime lock, journal, marker, admission identity, and recovery universe;
on a case-sensitive host, original-spelling protection prevents an alias from
becoming a second physical tree. Non-NFC paths are rejected before startup. The
caller-selected private state directory may not contain or equal the stable
`.genes/tooling` control root. The public output root cannot contain or be
contained by that control root either. V1 persistently binds one public root to
one entry file, because two entry files may both claim the same generated
sibling modules. A second entry for that root fails before recovery or Haxe
execution, even after the first process exits. The entry-owner record becomes
visible only after all of its bytes are safely written. For compatibility with
an interrupted write, a restart removes an uncommitted private owner file. A
damaged final owner, non-canonical owner, or linked owner still fails closed.

A small owner file, called the project lifetime lock, covers the complete
project root. Thus, two development sessions cannot publish project-relative
extra files at the same time. This rule also applies when their main output
folders differ. A host that needs multiple output graphs must coordinate them
through one development session. The narrower locks remain part of safe
recovery and upgrade handling. If a crashed update remains under another output
folder, a new folder stops before publishing and identifies the unfinished
work. Restart the original output first; after its update is recovered or
rolled back, the new folder can start.

### Upgrading older session state

Earlier DevelopmentSession builds stored their lock, journal, and accepted
marker beside one output entry instead of beside the whole output directory.
The current session upgrades that state before it reads source files or starts
Haxe:

1. hold the old entry lock and the new output-directory lock.
2. finish or roll back any old journal.
3. record exactly which old marker and generated manifest are being upgraded.
4. replace the old marker with a stop record, so an older Genes process fails
   instead of publishing after the upgrade.
5. write the one-entry owner for the output directory.
6. write a root-scoped marker with the same accepted generation facts.

The receipt, stop record, owner, and new marker are each published through the
recoverable artifact writer. A process may stop after any step. The next start
checks the exact bytes and continues safely. Until the final marker exists, the
previous generated files remain the accepted files. If two older entries claim
the same output directory, startup refuses to choose between them. The project
must move one entry to a separate output directory before it can upgrade.

The old marker and the live Genes ownership manifest must contain the same
manifest digest. This comparison proves that the marker describes the current
generated tree. Migration stops before it writes a receipt if they differ.

The upgrade is one-way. The stop record is a permanent migration fence. The
released v1 client cannot parse this fence, so it stops when it uses the same
entry. Supported installations must not downgrade the tooling package after
migration. An old client started manually with another entry uses another old
lock path and does not know the root-scoped protocol. V2 cannot force that
unsupported client to read the new lock.

The migration receipt records history. Later root-scoped builds can publish new
generations without comparing the current generated manifest with the old
entry-scoped manifest in that receipt.

Generated output, prepared public files, and validator receipts may not use any
path below `.genes/tooling`. The whole directory stores locks and recovery
records for all outputs, so an ordinary generated file must never replace one
of those records.

Root markers written before supplemental files were introduced remain
readable. Version 2 names only the Genes output tree. Version 3 also names each
extra file. Version 4 adds whether preparation or validation created that file.
During restart recovery, the session uses the same digest shape as the saved
marker. It does not add a field to an older record and then reject valid work.
Startup and HXML re-inventory also compare every saved extra file with the
current authored inputs. If a generated path has become authored source, the
session stops and leaves that file untouched instead of removing it as stale
output.

Library expansion is part of invocation authority. A lower-level HXML inventory
may list `-lib` requests without resolving them, but DevelopmentSession requires
an authoritative resolver for every discovered library. `resolveLibrary`
supports one distinct library. `resolveLibraries` supports several libraries
and receives each adjacent group in authored order, matching Haxe 4.3.7's one
`haxelib path` call for that group. A normal option starts a new group.

The resolver returns the exact ordered arguments that Haxe would receive plus
the files that prove the result. The plan flattens those arguments and does not
pass `-lib` to Haxe again. Both callbacks receive the same frozen environment
lookup used by HXML expansion. “Resolver returned empty argument and proof
lists” is distinct from “no resolver was provided”; only the former is a
complete closure.

A trusted resolver can also return exact external package folders in
`allowedRoots`. The session checks each folder before it accepts a returned
class path or proof file. This lets a package resolver discover selected
package locations without making the host trust a complete shared cache.

The frozen invocation is the authority for the working directory, environment,
and ordered top-level HXML entries. The `hxml` option cannot supply competing
copies of those values. HXML uses Haxe 4.3.7 whole-line parsing and `%NAME%`
expansion. V1 rejects authored CWD and resource options rather than claiming a
partial model. The host explicitly lists every trusted source or proof folder
in `hxml.allowedRoots`. An external library can be outside `projectRoot`, but
an undeclared path cannot enter the plan. Entry, occurrence, class-path, and
resolved-library paths are checked for links before compilation.

The host invocation contains only ordered top-level HXML files. The executable
invocation instead receives the sealed flattened arguments from those files
and library resolutions. Source class paths reject symbolic links because Haxe
may follow them while the safe watcher does not. Accepting both behaviors would
let the compiler read a change that the session could miss. A class-path
directory may still be missing at startup. The session watches its checked path
so a generator or developer can create it and cause a later build. Project
events keep project-relative paths. External inputs use
`@external/<root-index>` for a root. A child adds its path after that name.
Machine-local folders stay private.

Authored HXML selects no target. Under the reviewed Haxe 4.3.7 policy, the
session rejects JavaScript and every alternate target selector, then appends
one private `--js` target and one private Genes target itself. The Genes target
is `-D genes.output_descriptor=<fixed path>`; the file at that path names the
entry in the candidate of this build, so the define value, and with it the
Haxe compiler-server cache, stays the same for every build. If Genes
does not activate, ordinary Haxe output remains inside the disposable candidate
stage and a missing Genes ownership manifest prevents publication.

The first project path segment `@external` is reserved for private external
input names in public events. A project input or public output must use a
different first segment.

The session rejects HXML `--cmd`, `--run`, `--interp`, and `-x`. Those Haxe
options can run a shell command or the compiled program before the private
candidate has passed the host's checks. It also rejects `--xml` and `--json`
because they write extra files, and rejects dump/message-log defines plus
display, prompt, no-output, compiler-server, and multi-compilation modes. A host
that needs a follow-up command or side output must own it explicitly and run it
only after an accepted generation. A later supported Haxe version needs a new
reviewed compiler-I/O policy rather than silently inheriting this table.

For ordinary one-value options, `--name=value` and `--name value` are checked
as the same input. Haxe 4.3.7 also has a small group of options that it handles
before that ordinary parsing step. Their inline spelling can mean something
different: `--run Main` runs a program, but `--run=Main` is rejected. The HXML
inventory therefore rejects inline spellings for this reviewed group instead
of changing the author's input into a different Haxe command. The same rule
explains why inline library forms such as `--library=sample` are rejected.

The complete Haxe 4.3.7 group is:

```text
-C --cwd --connect --server-connect --server-listen --wait --run
-L --library -lib --jvm --java -java --cs -cs --display
```

Some inline forms fail in Haxe. Other inline forms do nothing. The inventory
rejects both outcomes because neither one has the separate-value meaning.
Ordinary inline options remain supported even when their value ends in `.hxml`.
The compiler request keeps that option inside a small private HXML file and
uses a private environment placeholder for its checked value. Haxe classifies
the placeholder as ordinary data first, then expands it back to the exact value.
This is necessary because Haxe 4.3.7 tries to open any argument ending in
`.hxml` as another build file, including an option's separate value. The private
file is removed before generated output can be validated or published. This is
a DevelopmentSession feature. The standalone HXML inventory rejects the form
because its returned arguments are safe to pass directly to Haxe and it does
not own a private build directory.

The host may supply environment overrides with the Haxe invocation. Whenever
it resolves the plan (at startup, and when an HXML or library provenance file,
the process environment, or an extra input with `reinventory` or
`restartCompiler` changes), the session combines them with the current Node
process environment,
copies the complete result, includes it in the compiler-server identity, and
passes those exact values to Haxe. An ambient `PATH`, `HAXELIB_PATH`, or
`HAXE_STD_PATH` change therefore starts a compatible server instead of silently
reusing one created with older settings.

The executable is an absolute native Haxe binary, not a command line. On
POSIX, a trusted Node child receives the copied Haxe environment through a
private pipe and then replaces itself with Haxe through raw `execve`. Only the
standard streams survive a successful replacement, so that PID becomes the
Haxe PID. A kernel `ENOEXEC` error fails the launch and cannot invoke a shell.
If the configured temporary directory is too long for a POSIX socket path,
tooling uses a private mode-0700 directory below `/tmp`. The child exit or
compiler-server readiness remains the final success evidence. On Windows, the
session starts the canonical Haxe `.exe` directly with structured arguments
and `shell: false`.

This boundary does not sandbox hostile Haxe macros. Macros are compile-time
programs and can use filesystem and process APIs. V1 trusts the selected Haxe
toolchain, resolved libraries, and project macro code; macro-owned external
inputs must be declared as `extraInputs` when they affect rebuild correctness.
Confining arbitrary macro reads and writes requires an operating-system sandbox
and is intentionally outside this protocol.

If an HXML edit is read successfully but Haxe then reports a source error, the
failure is reported as a compile failure. “HXML inventory failed” is reserved
for errors that actually prevented the session from understanding the HXML
input graph.

The accepted marker records both the portable output identity and its original
project-relative spelling. Case aliases still share one lock and recovery
scope. On a case-sensitive filesystem, a later session must reuse the original
spelling instead of looking for prior files in a different physical directory.
Only the two exact output roots and entry files can prove that two spellings
name the same object. All four paths must exist as normal files or directories.
A symbolic link cannot provide this proof. If a crash leaves the entry absent,
restart with its original spelling.

## Explicit replacement of an existing generation

A stopped host may install a new, complete generated tree through its trusted
build or integration workflow. The old acceptance marker then describes a
different tree. Ordinary restart must reject that difference.

Legacy entry-scoped v1 state must migrate with its original accepted tree
intact before the host installs a replacement. The digest helper observes
root-scoped records only; null does not prove that no legacy record exists.
If the tree was replaced prematurely, preserve it separately and restore the
exact accepted bytes before migration. Missing accepted bytes require recovery
from trusted history; deleting the marker is not a supported recovery path.

The optional `existingGeneration.replace` request binds the exact prior marker
SHA-256 to a complete replacement inventory. The public read-only
`readExistingGenerationMarkerDigest` helper exposes the digest without exposing
private control paths. Startup holds the existing writer lock before checking
the request and invoking host validation. The marker transaction then compares
every claimed file and the old marker again. It changes only the marker; the
installed application files are unchanged transitions in the transaction.

The existing event protocol is unchanged. Acceptance emits an external
generation, resolves `firstAccepted`, and precedes the initial normal build.
Replacement advances both generation and revision from the prior accepted
record. First import starts at one; ordinary recovery retains its identifiers.
An exact replacement retry also retains the committed identifiers. The version-5
accepted marker stores a digest of the prior marker, normalized complete claim,
scope, and admission policy. After a crash, the host can submit the same request
without knowing whether publication committed. Startup rechecks the live files
and host validation, then reuses the accepted result without another publication.
Ordinary publication clears this replacement identity. Changed requests and
retries after a later accepted generation fail; there is no historical receipt
lookup. Older marker formats remain readable but do not provide this retry proof.
If that build fails, the admitted replacement remains available. Omission of
the new option preserves ordinary restart behavior. The additive conformance
vector `existing-generation-replacement-survives-first-build-failure` exercises
this boundary through the native runtime, using a prior record with a different
manifest digest. The runtime suite covers rejected and racing claims as well.
Native crash observers repeat the same request before marker commit, after
marker commit, and after journal cleanup.

Supplemental files retain their recorded roles. An explicit replacement cannot
silently drop a previously owned supplemental path. Newly claimed supplemental
files require exact validator output. Version-3 records lack role information
and require a normal successful build before replacement. Do not delete a
marker or change the state directory to bypass this check. See the
[public handoff example](../../README.md) for the request shape.

## Publication and reads

Filesystem publication moves more than one file. A request that reads a
generated file during those moves could otherwise observe mixed generations.

`acquirePublishedRead()` gives a host one read lease. Publication takes the
write side of the same writer-priority gate. Candidate generation and
validation stay outside the gate; only physical public commit waits. No
accepted event is emitted until the commit completes.

This protects one generated-file read from overlapping commit. It does not
promise a page-wide snapshot across several HTTP requests; versioned browser
URLs would be required for that stronger model.

## Agent and automation use

The protocol is intentionally friendly to unattended tools:

- stable protocol versions and vector IDs replace prose matching;
- sequence, revision, and generation numbers make causality explicit;
- `inspect()` gives a late-attaching client one complete current snapshot;
- structured failure phases distinguish compiler, validator, publication,
  and shutdown errors;
- `waitForIdle()` gives tests a real barrier instead of a timing-only sleep;
- `reconcile()` asks the existing watcher for an authoritative comparison and
  reports whether it succeeded. The two pre-publication comparisons are
  admission gates: an unknown input state never counts as “no changes.”
- Publication reads the complete live result again after host admission. If an
  outside writer changes a file during that callback, the session stops and
  does not announce an accepted generation or overwrite the outside bytes.
- `firstAccepted` gates a dependent service without polling files;
- `close()` and read-lease release are idempotent;
- human terminal formatting is an adapter over the same event records.

The later `genes watch` command will expose these records as a JSON-lines mode.
Its human mode may be friendlier, but agents will not need to strip ANSI or
guess whether a log sentence means success.

An in-process client closes the attachment race by subscribing first and then
calling synchronous `inspect()`. It keeps buffered events with a sequence
greater than the snapshot's `lastSequence`; older buffered events describe
current facts already represented by `state`, `newestRevision`, `accepted`, or
`lastCompilerEvent`. Input paths, build starts, generated candidates, and
superseded candidates at or below the cutoff are intentionally historical; a
late client does not need to replay them to act on the current session. The
snapshot's compiler event is historical evidence, not a liveness guarantee.

For example, if a compiler fallback is delivered to the subscription while
`inspect()` is running, either it has a sequence greater than the snapshot and
is kept, or its sequence is covered by `lastSequence` and the same fallback is
present in `lastCompilerEvent`. The conformance corpus includes this race.

An automation client should follow this pattern once the runtime and CLI are
implemented:

```text
start the session
  -> wait for firstAccepted before starting a dependent server
  -> remember the last accepted generation and manifest digest
  -> react only to structured generation-accepted events
  -> on failed, inspect phase/recoverable/retained instead of exiting blindly
  -> use waitForIdle in tests, never a guessed sleep
  -> close once; repeated close calls are safe
```

External `invalidate()` calls are accepted only after recovery, inventory, and
watch registration complete. This keeps revision 1 the first build and prevents
startup-time events from racing recovery. The registered watcher already
reconciles the input graph before that first revision, so callers do not need to
inject a synthetic startup change.

An agent must not modify the public generated tree to “help” recovery. The
session owns publication and the host owns admission; bypassing either one
would invalidate the last-good guarantee.

## What remains host-owned

The session owns deterministic generation mechanics. The caller still owns:

- locating Haxe and constructing its arguments;
- the application validator and typed diagnostic model;
- framework-server startup, reload, restart, and browser behavior;
- top-level signal handlers and user-facing command names;
- which additional non-Haxe files should invalidate which policy.

The public output entry and its module contract are fixed for one session.
Changing the output root, entry, module format, or framework configuration is
therefore a host lifecycle operation: close the old session, create one with
the new options, and restart the host when its own policy requires it. V1 does
not emit a guessed `host-restart-required` event or compare opaque framework
facts. That keeps browser, desktop, mobile, server, and embedded restart rules
where their authoritative configuration lives.

Genes therefore does not start a framework server or an arbitrary shell
command. Browser, desktop, mobile, server, device, and future framework
adapters consume the same accepted file deltas and lifecycle facts, then
choose their own reload or restart behavior. The generic protocol contains no
framework names and does not assume a browser.

## Conformance files

- [`protocol.schema.json`](protocol.schema.json) defines the serializable v1
  event record and current-snapshot shape.
- [`vectors.schema.json`](vectors.schema.json) defines the portable scenario
  corpus.
- [`vectors.json`](vectors.json) records startup, admission, scheduling,
  compiler, publication, read-barrier, shutdown, and module-preview
  expectations.

The `inline-hxml-option-stays-private` scenario checks the complete special
case: the compiler sees one checked private HXML input and its matching private
environment value, validation and publication do not see the helper, and the
session finishes ready with ordinary public output only.

The scenario scripts name deterministic harness stimuli, not public methods.
The implementation PR must execute every released vector through controlled
dependencies and keep each vector ID paired with a real runtime assertion.

# Haxe-authoritative React HXX (`.tsx`, `.jsx`, `.ts`, and `.js`)

genes-ts includes a **compile-time JSX/HXX macro** so you can write TSX-like
markup in Haxe and get idiomatic checked React source in four output profiles.

Key properties:
- **Compile-time only** (no runtime template engine)
- Tags, component props, handlers, spreads, and children are checked by Haxe
  against real Haxe types before any output is committed.
- `{ ... }` interpolations remain real, contextually typed Haxe expressions.
- TypeScript checks `.tsx` and `.ts` output independently as a parity oracle.
- One validated semantic plan emits typed TSX, type-erased JSX, typed
  `createElement`, or equivalent classic JavaScript calls.

## Requirements

- TypeScript source profiles use `-D genes.ts`; classic ESM omits it.
- Install `react` and `react-dom` for runtime execution.
- TypeScript source profiles also need `@types/react` and `@types/react-dom`.
- React 19 projects should add `-D genes.ts.jsx_import_source=react`. Both the
  `.tsx` and typed `.ts` profiles can emit `JSX.Element` annotations; this
  define adds the canonical module-scoped `import type {JSX} from "react"`
  instead of depending on the global namespace removed by React 19. Add the
  same define to classic JavaScript builds that use `-D dts`; their generated
  declarations receive the import while the runtime JavaScript stays
  unchanged.
- Classic inline markup is opt-in with `@:jsx_inline_markup`,
  `-D genes.react.inline_markup`, or `-D genes.react.inline_markup_all`.
  The explicit `jsx("...")` macro already creates marker intent without that
  parser-level opt-in.

## Four output profiles

Genes supports all four from the same HXX source:

1) **TSX mode** (`.tsx` output)
   - Emit `.tsx` and print real TSX markup.
   - Configure TypeScript with `jsx: "react-jsx"` (recommended).

2) **Low-level mode** (`.ts` output)
   - Emit `.ts` and lower JSX into `React.createElement(...)`.
   - Useful when you want plain `.ts` output (or when TSX is undesirable).

3) **JSX mode** (`.jsx` output)
   - Omit `-D genes.ts`; Haxe types are erased while JSX syntax remains.
   - Internal imports use runtime-correct `.js` specifiers for the JSX transform.

4) **Classic JavaScript mode** (`.js` output)
   - Omit `-D genes.ts`; JSX lowers directly to React-compatible runtime calls.

Selection is based on the `-js` output filename extension:

```hxml
# TSX mode
-js src-gen/index.tsx
-D genes.ts
-D genes.ts.jsx_import_source=react

# Low-level mode
-js src-gen/index.ts
-D genes.ts
-D genes.ts.jsx_import_source=react

# Type-erased JSX mode
-js src-gen/index.jsx
-D genes.react.inline_markup

# Classic JavaScript mode
-js src-gen/index.js
-D genes.react.inline_markup
# Required with React 19 when this profile also enables `-D dts`.
-D genes.ts.jsx_import_source=react
```

## Basic usage: `jsx("...")` template

```haxe
import genes.react.JSX.*;

function render(title: String, completed: Bool) {
  return jsx('
    <div className={completed ? "done" : ""}>
      <h1>{title}</h1>
    </div>
  ');
}
```

Supported syntax (intentionally small, TSX-like subset):
- Tags + nested tags
- String attrs (`className="x"`)
- Expr attrs (`onClick={handler}`)
- Boolean attrs (`disabled`)
- Spread attrs (`{...props}`)
- Children as text and `{haxeExpr}`
- Fragments in templates (`<>...</>`)

Notes:
- `jsx(...)` expects a **string literal** (for stable codegen).
- Interpolations are parsed with `Context.parseInlineString(...)`, so `{ ... }`
  must be valid Haxe and diagnostics retain the authored expression span.

## Inline markup (default in TypeScript mode)

Inline markup enables writing:

```haxe
return <div className="x">{title}</div>;
```

The build macro is installed automatically by `-lib genes-ts` (via
`extraParams.hxml`). In `-D genes.ts` builds it rewrites inline markup for every
class by default. Disable it globally with
`-D genes.react.no_inline_markup`, or for a single class with
`@:jsx_no_inline_markup`.

Outside TypeScript mode, the parser rewrite remains opt-in. Use
`@:jsx_inline_markup` for one class, `-D genes.react.inline_markup` for the
scoped switch, or `-D genes.react.inline_markup_all` globally. Once rewritten,
classic Genes consumes the same `JsxPlan` and emits React-compatible
`createElement`/`Fragment` calls; no marker extern remains at runtime.

Example of the narrow opt-in outside TS mode:

```haxe
@:jsx_inline_markup
class MyView {
  function render(title: String) {
    return <div>{title}</div>;
  }
}
```

Haxe inline markup has XML constraints, so prefer `jsx("...")` templates when you
need fragment roots (`<>...</>`) or tags that aren’t valid XML names.

## Component tags from the same package

In TSX, a component is often a function exported from a file of the same name.
The Haxe form is a module-level function in a module of the same name. A tag
can use such a component from another module of the same package without an
import:

```haxe
// ui/Badge.hx
package ui;

typedef BadgeProps = {
  final label: String;
}

function Badge(props: BadgeProps): Element {
  return <span className="badge">{props.label}</span>;
}

// ui/Card.hx
package ui;

function Card(): Element {
  return <article><Badge label="New" /></article>; // no `import ui.Badge;`
}
```

Before, `<Badge>` in `ui.Card` failed with `Unknown identifier : Badge`, as the
plain Haxe expression `Badge` does there: Haxe finds the other *types* of a
package without an import, but not the module-level fields of its other
modules. Each component module had to import its neighbors.

The rule: a tag means what the same name means in a Haxe expression at that
place. Only where Haxe finds nothing does the tag mean the module field of the
current package. A tag `<Name>` whose name is one identifier resolves in this
order:

1. Haxe's own lookup: local variables, fields, the module's own declarations,
   imports (also those of `import.hx`), and the types that Haxe finds without
   an import. Whatever this finds keeps its meaning, so a tag that compiled
   before names the same component now.
2. When Haxe finds nothing, that is, it reports `Unknown identifier : Name` at
   the tag, the public module-level field `Name` of the module `Name` in the
   current package. That is the field that `import ui.Badge;` brings into
   scope, and the generated TypeScript and JavaScript are the same as with
   that import.
3. Otherwise Haxe's error stays, unchanged and at the tag.

Only `Unknown identifier` starts step 2. A name can exist and still fail to
type, and then the tag keeps Haxe's error instead of becoming the module
field. For example, in a static function of package `ui`, a tag `<Badge>`
that names an instance field `Badge` of the class fails with
`Cannot access Badge in static function`, although `ui.Badge` declares the
function `Badge`. The same holds for an imported private field
(`Cannot access private field Badge`), an imported macro function
(`Macro functions must be called immediately`), and a type parameter
(`Only @:const type parameters on @:generic classes can be used as value`).
Haxe gives a macro only the message and position of an error, so HXX
compares the message text; if a later Haxe changes that text, step 2 stops,
and tags fail with Haxe's error rather than resolve to another name.

One case is ambiguous. If Haxe finds a *type* named `Name` that cannot be a
component (it has no `@:genes.jsxComponentProps`), and the current package
also has the module field `Name`, the build fails at the tag:

```text
[GTS-HXX-TAG-006] Tag `<List>` is ambiguous: here Haxe resolves `List` to the
type `haxe.ds.List`, which is not a component, while module `ui.List` of the
current package declares the module-level field `List`. Import that module
(`import ui.List;`) to use the field, or rename one of them.
```

Here a module `ui/List.hx` declares a function `List`, and Haxe's lookup finds
the standard `List` class. Before, this tag failed with `GTS-HXX-TAG-002`
because the class is not a component. HXX does not choose between the two
names; the import that the message suggests makes step 1 find the function.

A capitalized tag that resolves to a string enum-abstract value, a constant
`String`, or an imported static `String` field fails at the tag with
`GTS-HXX-TAG-007` instead of turning into an HTML element:

```text
[GTS-HXX-TAG-007] Tag `<Link>` resolves to the string value `"link"` from enum
abstract `ui.ButtonVariant` (module `ui.Button`), not a component. Capitalized
HXX tags name components. Import the component under another name (for example
`import pack.Link as LinkComponent;`), or import only the needed types instead
of `import ui.Button;` (including in `import.hx`).
```

In Haxe, importing a module that declares `enum abstract ButtonVariant(String)
{ final Link = "link"; }` (directly or in a folder's `import.hx`) brings the
value `Link` into scope and shadows an imported component `import ui.Link;`.
Without this check, `<Link href="/x">Go</Link>` would emit the HTML element
`<link href="/x">Go</link>` with no error. Fix it by aliasing the component
import (`import ui.Link as LinkComponent;`) or importing only the needed types
(`import ui.Button.Button;`) instead of the whole module. Local `String`
variables and current-module non-inline `String` fields (such as
`final Tag = "h2"; <Tag>Title</Tag>`) stay supported as dynamic intrinsic tags.

Not covered: dotted tags (`<ui.Badge>` is an intrinsic tag name), modules of a
parent package or of a wildcard import (`import ui.*;` does not import
module-level fields in Haxe either), and editor completion of such names.
Hover and go-to-definition on such a tag answer for the module field.
Props types of the other module, such as `BadgeProps`, still need an import
or a qualified path when the module names them.

The top-level package is not covered either, nor a name for which a top-level
module of that name exists. There Haxe reports
`Module Badge does not define type Badge` instead of `Unknown identifier`, and
it reports that before it checks for an instance field or a type parameter of
that name. That message therefore does not prove that nothing has the name,
so such a tag keeps Haxe's error and needs the import.

The implementation is `genes.react.internal.HxxComponentTag`.
`yarn test:genes-ts:tsx` builds `tests/genes-ts/snapshot/react/module-tags`
in TSX and classic JavaScript, runs both, and checks that a local variable, an
import, and a component class keep their meaning. It also checks
`GTS-HXX-TAG-006` (`hxx_negative_module_tag_ambiguous` in `Negative.hx`).
`yarn test:genes-ts:hxx-diagnostic-ranges` (also run by the TSX gate) checks
that each error above keeps Haxe's message at the range of the tag name:
`tests/genes-ts/snapshot/react/negative/moduletag/KnobErrors.hx` and
`hxx_negative_module_tag_top_level` in `Negative.hx`.

## Editor support

An editor such as VS Code with the Haxe extension asks the Haxe compiler about
one cursor position at a time: hover, go-to-definition, find references, and
completion (the Haxe display protocol). Inside markup, these requests answer
for the Haxe code that you wrote, as they do outside markup:

| Cursor | Request | Answer |
| --- | --- | --- |
| `<Ba\|dge label={greeting} />` | hover, definition | the `Badge` function and its declaration |
| `<Me\|ter level={1} />` (module field of the package, no import) | hover, definition | the `Meter` function of `Meter.hx` and its declaration |
| `<Badge la\|bel={greeting} />` | hover, definition | the prop `label: String`, its documentation, and its declaration in the props type |
| `<Badge la\|bel={greeting} />`, `<Badge la\| />` (unfinished), `<Badge \| />` | completion | the props that the props type declares |
| `label={gree\|ting}`, `{gree\|ting}` | hover, definition | the local `greeting: String` |
| `{props.la\|bel}`, `{props.\|}` | completion | the fields of the props type |
| `<\|Badge`, `<Bad\|` (unfinished), `{\|}` | completion | locals, fields, and types in scope |
| `onClick={event -> event.\|}` | completion, hover | the contextual `MouseEvent<ButtonElement>` |
| `{items.map(item -> <li>{it\|em}</li>)}` | hover, definition | the callback parameter `item` |

Go-to-definition answers with the range of the declared name, as it does in
plain Haxe, in every module that Genes' build macros process and in both
output profiles: parameters (of methods, local functions, `@:async`
functions, and markup callbacks, with or without a default value), local
variables (also a local variable used as a tag, such as `final Card = Badge;
<Card />`), catch variables, object-literal keys, and methods. Before this
support, a hover or
definition request inside markup failed with `jsx() expects a string
literal`, completion listed every compiler metadata name, an unfinished tag
name failed as an unknown identifier, definition on a parameter or a catch
variable answered `[null]`, and definition on a local variable or on some
methods selected the whole declaration.

How it works: before Haxe types a function for an editor request, it marks
the innermost expression under the cursor. For markup, that expression is the
markup string itself, because Haxe cannot see inside it. When the cursor is in
the markup, the `jsx()` macro moves the marker to the authored expression under
the cursor, using Haxe's own marking rules
(`genes.react.internal.HxxDisplay`). Haxe keeps the position of each
declared name in a field that a rebuilt macro object loses, so Genes' build
macros now keep the objects they change, or copy them with those positions
(`genes.util.NamePositions`), and the inline-markup rewrite changes only the
markup nodes. A normal build creates no marker, and its generated
JavaScript and TypeScript are unchanged.

**On a compilation server.** Editors run the Haxe compilation server
(`haxe --wait`). After a build, the server keeps each file's typed module.
For an editor request, Haxe then types only the field under the cursor
again, from its unprocessed syntax and without build macros. Inside markup
that failed with `Markup literals must be processed by a macro`. Genes
therefore invalidates the display file for an editor request with a cursor
when the file's classes held markup at their last build, so the server types
the module with its build macros, as it does without a server. The cost is
the same as an edit of that file: the request retypes the module, and the next
build retypes the modules that depend on it. Files without markup keep
Haxe's fast path. One case is not covered: markup typed into a file that had
none when it was last built answers only after the next build.

**Prop names.** A prop name such as `label` is only a string in the records
that the `jsx()` macro builds, so no Haxe expression covers it. For an editor
request on a prop name, the macro builds one: a typed `null` of the tag's
props type (stored with `Context.storeTypedExpr`, so the exact type is kept),
and then `probe.label` for hover and definition, or the probe followed by a
dot for completion. Haxe answers as for `props.label` in plain Haxe. This
works for every kind of tag that HXX checks: a function component, a
component class or abstract with `@:genes.jsxComponentProps`, an intrinsic
element (from `genes.react.IntrinsicElements` or a configured provider), and
a generic component, whose prop types show the type arguments that the prop
values select (`options: Array<String>` for `<Pick options={names} />` with
`names: Array<String>`). A type argument that HXX cannot read from a simple
value, such as a call, stays unknown in the answer.

A name that the props type does not declare, such as `key` on a component,
answers nothing for hover and definition. Completion lists the declared props
also on an unfinished or misspelled name and in the space between the
attributes of a start tag; the text that a chosen item replaces runs from the
start of the name to the cursor, as for a field name after a dot. Completion
lists Haxe field names: for a prop field with `@:native`, the name in markup
differs.

Not answered yet: intrinsic tag names such as `div`, signature help inside
markup, completion of a prop name in a start tag that is not closed yet
(`<Badge la|` without `/>` or `>`, which the markup parser rejects), and
references from markup to a prop. With the cursor between
the dot and an existing field name (`{props.|label}`), Haxe's own parser for
macro strings reports `Unexpected label`; completion after a newly typed dot
(`{props.|}`) works.

`yarn test:display-protocol` asks the compiler each of these questions in a
cold process, asks a subset again through a compilation server after a
normal build and after a `--no-output` build, and compares the exact answers:
item kinds, names, types, and source ranges.

## Output capability table

| Profile | Authoring input | Current lowering contract |
| --- | --- | --- |
| TSX automatic (`.tsx`, `-D genes.ts`) | Inline markup or `jsx("...")` | Emits JSX/TSX after Haxe validation; TypeScript checks parity. Runtime string tags use the planned factory namespace. |
| TSX classic (`.tsx`, plus `-D genes.ts.jsx_classic`) | Inline markup or `jsx("...")` | Emits JSX/TSX plus the required `React` namespace import. |
| TS (`.ts`, `-D genes.ts`) | Inline markup or `jsx("...")` | Lowers to typed `React.createElement(...)`; statically known tags include tag-specific `satisfies` prop checks. |
| JSX (`.jsx`, without `-D genes.ts`) | `jsx("...")`, or opted-in inline markup | Keeps JSX syntax while erasing Haxe types; runtime string tags use the planned factory namespace. |
| Classic Genes JS | `jsx("...")`, or opted-in inline markup | Lowers the same ordered intent to plain React-compatible `createElement(...)`/`Fragment` calls. |

`src/genes/JsxPlan.hx` owns marker recognition, tags/components, ordered
named/spread props, children, fragments, source provenance, and capability
selection before either printer runs. It also distinguishes a direct value
from a Haxe-lifted marker local, so property and child side effects are read
from their evaluated path instead of executing twice.

Those local linked records are compiler scaffolding, not mutable application
objects. Prepare ordinary values first, then use the carrier only in the linked
record path consumed by its marker. Reading it elsewhere, changing one of its
fields, or letting it escape that path fails with `GTS-JSX-INTENT-010`. A pure
pass-through alias remains valid, but mutating the carrier through that alias
does not. This rule matters because property names and list links are checked
at compile time while property and child values are read at runtime; allowing
the record to change could make those two views disagree. The focused
`yarn test:hxx-carrier-immutability` fixture proves that untouched local
carriers still evaluate side effects exactly once in TypeScript and classic
JavaScript, while unsafe use fails before prior output is replaced.

### Readable props when Haxe preserves evaluation order

An imported component can make Haxe lift the HXX property record into a local.
This is not an arbitrary temporary. It preserves the rule that property values
run before nested child expressions:

```haxe
final Status: StatusProps->Element =
  Imports.defaultImport("./components/Status.js");

final view = <Status label="Count" value={summary()}>
  <span>{count.get()}</span>
</Status>;
```

This does not mean every JSX operation compiles through a separate props
object. Haxe creates this local only when the typed expression needs that
evaluation point. The readable projection below cleans up a local that already
exists; it never introduces one merely to make the generated source look
different.

The typed Haxe tree evaluates `summary()` into the property carrier, then
evaluates `count.get()` for the child, and finally creates the element. Older
source-preserving output exposed the carrier protocol itself:

```tsx
const view = {
  "__genesJsxPropName": "label",
  "__genesJsxPropValue": "Count",
  "__genesJsxPropNext": {
    "__genesJsxPropName": "value",
    "__genesJsxPropValue": summary(),
    "__genesJsxPropNext": {"__genesJsxPropsEnd": true}
  }
};
const child = count.get();
const element = <Status
  label={view.__genesJsxPropValue}
  value={view.__genesJsxPropNext.__genesJsxPropValue}
><span>{child}</span></Status>;
```

TSX and JSX now keep the same evaluation points while spelling the temporary
as an ordinary property object:

```tsx
const view = {"label": "Count", "value": summary()};
const child = count.get();
const element = <Status label={view.label} value={view.value}>
  <span>{child}</span>
</Status>;
```

Inlining `summary()` directly into the final element while leaving `child`
above it would run the child first and change the program. The ordinary object
removes compiler vocabulary without making that unsafe move.

The HXX root carries a nominal candidate value, but that value is deliberately
not authorization. Another macro can mint it with `@:privateAccess`. It only
tells Genes that the root is worth checking for the readable projection.

The same cleanup also applies when an HXX element remains as a nested
temporary. For example, a component imported from an npm package may need to
stay after an observable child lookup:

```tsx
const props = {label: "Count", value: summary()};
const child = <ObservableComponents.Child />;
const element = <ImportedPanel label={props.label} value={props.value}>
  {child}
</ImportedPanel>;
```

Genes removes the linked-list field names from `props`, but it does not move
`element` into its parent or move the imported component read ahead of
`child`. ESM imports are live bindings, so that lookup timing can be observable
even though ordinary imports look like simple constants. This props cleanup
and nested-element inlining are therefore separate decisions.

That copied-candidate case is a rare compiler edge case, mainly relevant to a
macro that deliberately constructs or shares Genes' internal HXX expression.
It is not a normal React workflow or an application security claim. It matters
because the compiler must still fail closed for unusual valid macro input:
changing only some uses of the linked object could make a missed use read
`undefined`, while ignoring an extra effectful field could remove behavior.

Authorization comes from complete request-local accounting instead. The exact
carrier local must have one declaration, one static HXX element occurrence,
and no other typed occurrence anywhere in the module. That element may be the
root marker or a parser-created nested marker that remains scheduled. Its
initializer must be one
fully inline linked chain whose nodes contain exactly the name, value, and next
fields in their original evaluation order, followed by exactly
`{__genesJsxPropsEnd: true}`. Every parsed name, value expression, root, and
linked access path must agree with the already validated JSX intent. Each TSX
or JSX emitter then accounts for the marker, declaration, and every property
read exactly once before the staged output may commit.

This makes a forged candidate safe: a single exact static consumer may still
qualify because nothing can observe the linked representation, while a carrier
shared with another root, another nested element, a dynamic root, or any other
code keeps its linked shape. Provenance is not used as a security boundary.

A carrier containing a spread also stays unchanged for now: expanding the
spread earlier could observe a getter or a child-side mutation at a different
time. The same conservative rule applies when Haxe has already evaluated a
linked-list tail into a separate local; flattening across that seam could run
an effectful property twice. Duplicate property names and the special
JavaScript object-literal key `__proto__` likewise keep the carrier, because a
normal object would not represent them exactly. A runtime string tag also keeps
the carrier expected by its `createElement` fallback instead of mixing the two
representations. Typed `createElement` and classic JavaScript profiles keep
their existing explicit schedule and runtime output.

Extra or reordered protocol fields also keep the linked carrier. In
particular, an effectful extra field on the terminal object must still execute;
field-name lookup alone is never allowed to erase it.

## Canonical source JSX trees

Haxe sometimes lifts nested HXX elements into locals while it types the linked
property and child records. Those locals are useful to the Haxe typer, but in a
source-preserving `.tsx` or `.jsx` file they can make a single authored tree
look machine-generated.

For example, this Haxe:

```haxe
return <div>
  <span>{first}</span>
  <strong>{second}</strong>
</div>;
```

previously retained the compiler's intermediate shape:

```tsx
let span: JSX.Element = <span>{first}</span>;
let strong: JSX.Element = <strong>{second}</strong>;
return <div>{span}{strong}</div>;
```

Source JSX profiles now emit the canonical tree:

```tsx
return <div><span>{first}</span><strong>{second}</strong></div>;
```

This is not general-purpose local-variable optimization. `JsxPlan` permits the
rewrite only when all of these facts are present in the typed Haxe tree:

- the HXX parser marked the nested element or fragment as its own generated
  child; an authored local or ordinary marker call does not carry this fact;
- one exact declaration has one exact use in one direct parent child slot;
- the declaration and parent are in the same function and the same block, in
  source order;
- the parent marker is the direct value of a `return`, a local initializer, or
  an assignment to a local—not something found by searching inside a call,
  object, conditional, or other expression;
- the child and parent contain only values that are safe to move; and
- every block element crossed by the move is reorder-safe. Later generated JSX
  siblings are crossed from right to left only after they are independently
  proven removable.

The parser-owned child marker matters because a source position is only a map
back to the authored file. It does not prove who created an expression: another
macro or an authored declaration can share or copy the same range. The marker
is a typed, compile-only call with the same JSX meaning as the ordinary marker,
so all output profiles still validate and emit the same element. Only the
source cleanup plan uses its distinct typed field identity as provenance.

The safety check deliberately rejects calls, mutation, control flow, dynamic
tags, property and array reads that could invoke JavaScript getters or Proxy
traps, and unresolved spreads. A spread is movable only when it resolves to a
known plain object literal whose values pass the same check. JSX values already
captured by the HXX carrier stay on their evaluated runtime path.

Component tags are intentionally narrower than ordinary safe values. The first
sound version permits only an intrinsic tag such as `div`, a fragment, or a
component already held in a local variable. Every field-based tag stays
explicit, including static methods generated by Haxe. A JavaScript field read
can be supplied by a getter, native mapping, module wrapper, or Proxy, and the
typed Haxe field shape does not prove that read is unobservable. Keeping the
child local preserves the original `Child,Parent` read order. Code may read a
component field into a local first when it wants an explicit, stable lexical
value.

A direct named ESM import also keeps the generated child temporary. This case
looks safer because reading an import does not call a getter, but ESM imports
are *live bindings*: when the exporting module assigns a new value, later
reads by the importing module see that new value. Compare these two JavaScript
evaluation orders:

```tsx
// Parent is read first, then creating Child may replace the exported Parent.
return <Parent><Child /></Parent>;

// Child is created first, then the current Parent binding is read.
const child = <Child />;
return <Parent>{child}</Parent>;
```

The two forms normally render the same thing, but a custom JSX runtime can run
code while it creates `Child`, and that code can cause the exporting module to
replace `Parent`. The nested form would use the old parent while the temporary
form would use the new one. `@:jsRequire` proves where a value is imported
from; it does not prove that the export can never change. Genes therefore
retains the child temporary unless a future compiler contract can prove that
the exact imported export is immutable. The focused test includes a small
native ESM program that observes both results, so this limit is based on
JavaScript behavior rather than generated-text preference.

Genes also does not rename the surviving parent merely because a generated
child disappeared. For example, Haxe may call that parent `tree1`; matching
spellings do not prove why Haxe added the suffix. Keeping `tree1` is harmless,
while guessing that `tree` became available can create duplicate JavaScript
declarations. A future name-reclamation feature would need a fact from the
lowering step that actually caused the suffix.

Authored locals remain authored locals, even when they are used once:

```haxe
final child = <span>{label}</span>;
return <div>{child}</div>;
```

Shared children also keep one declaration and multiple reads. If a child would
cross an effectful expression, Genes retains the necessary local and only
normalizes later children that are independently safe. This preserves call,
exception, and property-evaluation order rather than making JSX readability an
optimization that can change behavior.

Nested functions and nested blocks start independent candidate regions. The
planner counts local uses across the whole module so a captured value cannot
look disposable, but it never pairs a declaration and parent from different
functions or blocks. Expected uncertainty is conservative: if any required
fact is missing, Genes simply retains the local.

Accepted facts are checked again before a public output writer is opened. The
check uses the exact typed declaration, initializer, marker field, local-use
occurrence, parent child slot, function, and block recorded for the current
module. A disagreement is a compiler consistency error rather than permission
to fall back to matching names or positions. The source emitter then accounts
for exactly one declaration omission and one child substitution per fact. A
focused injected-failure test proves that a late accounting error leaves the
previous generated tree byte-for-byte unchanged.

These identities live only in one `JsxPlan`; they are never static or reused
between compiler requests. The focused suite builds an inlineable child, edits
it into an authored local, enters and leaves a direct component imported with
field-level `@:jsRequire`, and restores the first source through one warm Haxe
compiler server. A second server begins with the imported component and runs
the inverse order. Every middle build must reflect its current source, and each
restored build must exactly match its first complete output tree.

The imported-component steps also protect a lower compiler lifecycle boundary.
Dependency planning needs typed declarations for Genes' `genes.Register` and
Haxe's `js.Boot` runtime helpers. Those compiler objects are refreshed for each
request; keeping one in a macro static after the request ends can make Haxe
report that the helper is redefined on the next edit. Testing both request
orders guards the JSX plan and these helper declarations without treating JSX
names or generated text as lifecycle authority.

The normalization is intentionally limited to profiles that preserve JSX
syntax. Typed `.ts` and classic `.js` still emit the established explicit
`createElement(...)` sequence, so their runtime and snapshot contracts do not
silently change. Both source profiles keep the nested element's original HXX
source-map position.

Verification is owned by:

```bash
yarn test:genes-ts:tsx
yarn test:genes-ts:source-inline-server
yarn test:genes-ts:snapshots
yarn test:genes-ts:sourcemaps
yarn test:output-transaction
yarn test:output-quality
```

The identical-source fixture
`DualJsxMain.hx` renders through TSX, typed createElement, type-erased JSX, and
classic JS under `yarn test:genes-ts:tsx` and compares the resulting HTML
transcript.

A runtime string tag is different from a tag written directly in markup. For
example, migration code may pass a `String` whose value is chosen while the
program runs. HXX still checks that every property value is typed, every spread
is an object, and every child is renderable. Plain TypeScript output preserves
the exact inferred property-object type, but it cannot claim that the object
belongs to one particular HTML tag because that tag is not known yet. Static
tags such as `<a>` and components such as `<Button>` keep their stronger,
tag-specific TypeScript property checks.

## TSX runtime: automatic vs classic

Default expectation:
- TypeScript `jsx: "react-jsx"` (automatic runtime)

If your project uses classic runtime (`jsx: "react"`), add:
- `-D genes.ts.jsx_classic`

This makes genes-ts emit `import * as React from "react"` in `.tsx` modules that
use JSX markers.

Direct createElement profiles use a namespace module selected by:

```hxml
# Default is react; another module must expose compatible runtime and TS types.
-D genes.react.jsx_runtime_module=react
```

`-D genes.react.jsx_runtime_module=none` explicitly disables that capability.
If a module needs direct runtime calls (classic JS, `.ts`, or a dynamic string
tag in automatic TSX), compilation fails with `GTS-JSX-CAPABILITY-001` at the
original Haxe markup position before generated files are committed.

## Return type: `genes.react.Element`

The macro result is typed as `genes.react.Element`, which maps to TypeScript’s
`JSX.Element` in generated TS.

You can annotate your APIs with `genes.react.Element` to keep signatures clean.
When `genes.ts.jsx_import_source` is configured, Genes also emits the matching
type-only `JSX` namespace import for modules that use `Element` only in an API
or local annotation. This applies to both `.ts` and `.tsx` output: such a
module does not need to contain HXX markup merely to make `JSX.Element`
resolvable under strict TypeScript settings.

## Consuming existing components (TSX/JSX)

Use either:
- standard Haxe `@:jsRequire(...)` externs, or
- the macro helper `genes.ts.Imports` (recommended)

See `docs/typescript-target/IMPORTS.md`.

Example (default export):

```haxe
import genes.react.JSX.*;
import genes.ts.Imports;

final Button = Imports.defaultImport("./components/Button.js");

return jsx('<Button label="Save" />');
```

---

## Typechecking behavior (important)

Haxe is the primary checker. A component function's first argument is its exact
prop contract; `genes.react.ComponentType<Props>` and compatible wrappers can
declare a prop type parameter with `@:genes.jsxComponentProps(index)`. HXX uses
that identity to provide contextual callback typing, infer generic props, and
check required, optional, extra, duplicate, spread, and `children` values.
Extern and ordinary Haxe interfaces may extend other property interfaces; HXX
collects their public inherited fields before it checks the tag. This matters
for library contracts that keep common accessibility or callback properties in
a base interface. Closed recursive typedefs are valid too—for example, a tree
node may contain `Array<Node>`. HXX follows the fields once, checks every
concrete value it can observe, and recognizes the repeated typed declaration as
recursion rather than mistaking it for an unresolved type.

A callable component may return a React node directly or a
`js.lib.Promise<Node>`, matching React 19's async component contract. HXX checks
the value inside the promise, so the valid and invalid cases remain distinct
before TypeScript exists:

```haxe
static function AsyncPanel():js.lib.Promise<genes.react.Element> {
  return js.lib.Promise.resolve(<section>Ready</section>);
}

final panel = <AsyncPanel />; // accepted
```

A `Promise<{ label:String }>` is rejected with `GTS-HXX-TAG-003` because the
resolved value is not renderable. Haxe 4.3 reports the standard Promise through
its canonical `js.lib.Promise` module while leaving the class package array
empty; Genes deliberately uses that compiler-owned module identity rather than
guessing from the printed type name.

Zero-runtime Haxe abstracts over a closed property structure preserve that
structure in component arguments and spreads. This makes a typed host facade
usable without exposing an open record:

```haxe
typedef ButtonFields = { final label:String; }

@:forward
abstract ButtonProps(ButtonFields) from ButtonFields {}

final props:ButtonProps = { label: "Save" };
final button = <Button {...props} />;
```

HXX follows only a non-core abstract chain that terminates in an anonymous
record. It does not structurally erase nominal enum abstracts into their shared
primitive representation: a string literal outside an enum abstract's closed
constructors still fails the declared property contract. A scalar or callable
abstract is not spreadable, and a closed record abstract carrying `label:Int`
still fails against `label:String` with `GTS-HXX-SPREAD-002`. There is no
reflective field discovery, cast, or permissive catch-all.

Property contracts must remain concrete all the way through their nested
fields. HXX rejects `Dynamic`, Haxe's core `Any`, and `genes.ts.Unknown` in both
supplied values and declared component or intrinsic schemas; supplied values
also cannot rely on an unresolved monomorph. Fresh inference variables on a
generic component are different: Haxe binds them from checked HXX arguments,
so generic components retain their ordinary inference. Attribute-prefix
declarations follow the same rule because their one field type is the complete
contract for every matching property. A value typed as `Null<T>` fills only a
nullable or union contract; it cannot fill a required non-null `T` merely
because Haxe's JavaScript target can unify those types. `@:optional` spread
fields remain distinct from explicit nullable values: they represent possible
omission and are checked against required-field rules.

HXX keeps three absence contracts separate:

- `@:optional` means that an object may omit the property;
- `Null<T>` means that a supplied value may be Haxe `null`;
- `genes.ts.Undefinable<T>` means that a supplied host value may be JavaScript
  `undefined`.

For example, a required `Undefinable<String>` property must still be present,
and `Null<String>` cannot fill it. The bundled React DOM provider opts into
explicit `undefined` for its optional properties because React's TypeScript
definitions accept that form. This opt-in removes only the outer `Null<T>` that
Haxe adds internally for an optional field: a supplied Haxe `null` still fails
when React expects `T | undefined`. A provider can spell
`Undefinable<Null<T>>` when its real host contract intentionally accepts both.
A custom intrinsic provider keeps ordinary Haxe optional/null behavior unless
its class declares `@:genes.jsxOptionalValuesAllowUndefined`.

HXX also distinguishes a child that **might** come from a spread from one that
is **definitely** present. This matters when the component requires a child.
For example, this `Card` always needs one React element:

```haxe
typedef CardProps = {
  final children: genes.react.Element;
}

typedef MaybeChildren = {
  @:optional
  var children: genes.react.Element;
}

function Card(props: CardProps): genes.react.Element {
  return <section>{props.children}</section>;
}

final props: MaybeChildren = {};
final card = <Card {...props}><strong>nested child</strong></Card>;
```

`@:optional` means the field may be missing, so the spread alone cannot satisfy
`Card`'s required child. The nested `<strong>` supplies that required value. If
`props.children` is present, the nested child still wins because it comes after
the spread. TSX keeps that source order; typed `createElement` output places the
nested value last in the checked property object; classic `createElement`
passes it after the property object. All three forms therefore give `Card` the
same final child.

### `aria-*` and `data-*` attributes on a component

TypeScript accepts a hyphenated attribute on a component tag also when the
component does not declare it. HXX accepts the two standard families, `aria-*`
and `data-*`:

```haxe
typedef BadgeProps = { final label: String; }

final badge = <Badge label="New" aria-label="New item" data-test-id="badge" />;
```

The rules are:

1. A declared field wins. If `BadgeProps` has a field whose name, or whose
   `@:native` name, is `aria-label`, then its type decides. A required field
   must still be present, and it cannot be provided twice.
2. Otherwise the name must start with `aria-` or `data-`. The value must have
   the type that the same name has on an intrinsic tag. With the bundled
   provider that is `String`, `Int`, `Float`, or `Bool`. TypeScript does not
   check the value; HXX does, so an object, a callback, or `null` fails with
   `GTS-HXX-PROP-002`. So does a value of type `Null<T>`; use a value that is
   never `null`, or `genes.ts.Undefinable<T>` for one that can be absent. A
   spread follows the same rules, with `GTS-HXX-SPREAD-002`. There, an
   `@:optional` field has the type `Null<T>`, so HXX rejects it.
3. Every other undeclared name is an error, also another hyphenated name such
   as `x-label`, and also the camelCase name `ariaLabel`.

The component receives the attribute in its props object, but its props type
does not name it. The component must pass the attribute on, for example with a
spread, or the attribute has no effect. Declare a field when the component
reads the value itself.

The output keeps the name, value, and order. TSX and JSX print the attribute as
written. Classic JavaScript puts it in the props object. Typed `createElement`
output (`.ts`) also names it in the type argument, also when a spread supplies
it, because TypeScript has no exception for hyphenated names in a props object:

```ts
React.createElement<
  React.ComponentPropsWithRef<typeof Badge>
    & Partial<Record<"aria-label" | "data-test-id",
        string | number | boolean | null | undefined>>
>(Badge, {label: "New", "aria-label": "New item", "data-test-id": "badge"}
  /* satisfies ... */)
```

This is not a cast: TypeScript still checks that `Badge` accepts these props.

The value types come from the provider fields with
`@:genes.jsxAttributePrefix("aria-...")` and
`@:genes.jsxAttributePrefix("data-...")`. A component belongs to no provider, so
with more than one provider the value must fit each matching field. If no
configured provider has a matching field, HXX has no type for the value, and the
component must declare the name.

The declared type decides in every `-dce` mode. With `-dce full`, Haxe removes
the interface fields that no code reads, but HXX checks the fields that the
source declares. This is true for inherited fields and spread values too.

`yarn test:genes-ts:tsx` compiles
`tests/genes-ts/snapshot/react/hyphenated-props` in all four profiles, checks the
TypeScript output in strict mode, and compares the props that each component
receives.

### Choose `Element` or `Node` based on the real child contract

`genes.react.Element` and `genes.react.Node` answer different questions:

- `Element` means exactly one JSX element, such as `<strong>Save</strong>`;
- `Node` means anything React may render, including text, an element, an array,
  a promise accepted by the selected React types, or several nested children.

Use `Element` when the component genuinely requires one element wrapper. HXX
then rejects text, a missing child, and several separately authored children.
The rule also works through a typedef alias or a class that extends `Element`,
so library-specific element facades keep normal Haxe subtype behavior.

Use `Node` when the component deliberately accepts React's wider child
algebra. Do not widen an exact property to `Node` merely to silence a child
diagnostic; that changes the component's public contract. These checks happen
while HXX validates the Haxe source. Generated TSX still uses the selected
React runtime's ordinary `JSX.Element` and `ReactNode` types as a second,
independent TypeScript check.

`@:ts.optional` is not needed for this presence rule. That separate annotation
controls whether an optional value is represented with JavaScript
`undefined` in generated TypeScript. A direct `children={...}` property or a
required `children` field in a spread is definitely present, so combining
either one with nested markup still reports `GTS-HXX-CHILD-004`.

Array-shaped child contracts follow React's actual runtime shape. With
`children: Array<Item>`, one nested expression must itself be an `Array<Item>`:

```haxe
<List>{items}</List>
```

Two or more separately written children are collected into that array. One
scalar child is rejected because React would pass the scalar directly; it does
not create a one-item array automatically. Write `{[item]}` when a one-item
array is intended.

An imported extern class can name a closed property contract directly. This is
useful when `@:jsRequire` represents a React component as a class value rather
than a Haxe function:

```haxe
@:genes.compilerInternal
@:genes.semanticOnly
typedef LinkProps = {
  final to: String;
  final children: genes.react.Node;
}

@:jsRequire("react-router", "Link")
@:genes.jsxComponentProps("my.extern.ReactRouter.LinkProps")
extern class Link {}
```

The string must be a fully qualified Haxe type path. It is resolved by Haxe at
compile time; it is not emitted or interpreted at runtime. Both the generic
index and type-path forms fail closed when the referenced contract is missing,
open, or unsafe. `@:genes.compilerInternal` keeps an ordinary alias available
to generated code while hiding it from exports and declarations.
`@:genes.semanticOnly` is the narrower opt-in used above: it says the checker
is the only consumer and no emitted annotation may name the alias. Do not add
that second annotation to a type used by generated local code.

Direct generic function components keep Haxe's inferred property type in the
plain `.ts` createElement profile. For example, a checked call to
`GenericValue<Int>` emits `createElement<GenericValueProps<number>>(...)`
instead of allowing React's utility type to widen the generic argument to
`unknown`. If HXX cannot determine every generic parameter, it leaves the
specialization to React rather than printing a type parameter that is not in
scope.

Lowercase tags are resolved through the typed
`genes.react.IntrinsicElements` provider. A JSX runtime can replace it with a
comma-separated provider list:

```hxml
-D genes.react.jsx_intrinsic_providers=my.ui.IntrinsicElements
```

Provider fields use `@:genes.jsxIntrinsic("tag-name")`; prefix fields use
`@:genes.jsxAttributePrefix("data-")`. The field type—not its metadata
spelling—is the Haxe prop/value contract. Unknown tags and unresolved contracts
fail closed rather than falling back to a permissive top type. A provider also
cannot declare the same prefix twice: competing value types would make the
accepted contract depend on field order, so HXX reports
`GTS-HXX-SCHEMA-007` at the duplicate declaration. A weak component, intrinsic,
or prefix field fails with `GTS-HXX-SCHEMA-008` before its type can erase HXX's
compile-time guarantees. Prefixes such as `data-` and `data-count-` may not
overlap (`GTS-HXX-SCHEMA-009`), because the chosen contract would otherwise
depend on provider field order. A schema-changing annotation may appear only
once on a field (`GTS-HXX-SCHEMA-010`).

Give tags with the same properties the same typedef. Each module that contains
HXX loads every provider. Within one load, HXX checks a typedef once and gives
the result to every tag that names it, so the 90 bundled tags typed
`HtmlProps` cost one check. One compilation also keeps that result for the
modules that load the provider later, so an application with many HXX modules
checks each such typedef once. A tag declared with an inline structure, a
class, or a typedef with type arguments is checked by itself, in every module.
The result is the same in all cases: every declaration is checked, used or
not, and the first tag that names a weak typedef reports it.

Only the checked properties of a typedef are kept between modules. Tag names,
attribute prefixes, and the provider policy are read again for each module. A
typedef whose property type still waits for inference is also checked again
for each module, because a later use can still change it. Nothing is kept
between two compilations, including two requests to one compiler server.

The bundled provider is deliberately a reviewed common subset, not a loose
copy of every version of `@types/react`. If an application needs another valid
attribute, extend a typed provider or contribute the missing generic contract.
Do not work around a missing field with `Dynamic`, a cast, or a raw TypeScript
type string: those approaches would move the error past Haxe again.

The common SVG contract uses React's camelCase authoring names and accepts the
same closed string-or-number shape for dash presentation values:

```haxe
final pattern = "8 4";
final offset = 2.5;
final gauge = <circle
  strokeDasharray={pattern}
  strokeDashoffset={offset}
/>;
```

Haxe checks both values before output. TSX keeps `strokeDasharray` and
`strokeDashoffset`, while React writes the native `stroke-dasharray` and
`stroke-dashoffset` names when rendering DOM or server markup. A Boolean or
other unrelated value fails at its HXX attribute rather than being deferred to
TypeScript.

Native dialogs have a similarly focused contract. The bundled provider accepts
React 19's `open`, `closedby`, `onCancel`, and `onClose` properties while still
rejecting undeclared fields:

```haxe
final modal = <dialog
  open
  closedby="any"
  onCancel={event -> event.currentTarget.close()}
  onClose={handleAnyElementClose}
>Review changes</dialog>;
```

`open` is a checked `Bool`, so `<dialog open="yes">` fails with
`GTS-HXX-PROP-002` at the HXX attribute. The lifecycle callbacks receive
`SyntheticEvent<js.html.DialogElement>` in Haxe and preserve React's
`SyntheticEvent<HTMLDialogElement>` spelling in typed output. This is a
compile-time schema only: TSX/JSX keep the native `<dialog>` markup, and typed
or classic `createElement` profiles pass the same ordinary property object
without a wrapper or helper.

A named callback that accepts `SyntheticEvent<genes.react.DomElement>` is also
safe: every dialog is an HTML element, so the broader handler can work with the
more specific event. HXX accepts that direction but rejects a callback that
requires an unrelated target such as `InputElement`.

Intrinsic refs use the same Haxe-first contract. A callback receives the
mounted element or `null`. Tags with a focused schema—currently anchors,
buttons, dialogs, and inputs—carry that exact element identity:

```haxe
final action = <button
  type="button"
  autoFocus
  ref={element -> {
    if (element != null)
      element.focus();
  }}
  onClick={event -> {
    if (event.currentTarget.disabled)
      event.currentTarget.focus();
  }}
>Save</button>;
```

Here Haxe checks `element` as `Null<js.html.ButtonElement>` (and `<input>`
callbacks as `Null<js.html.InputElement>`) before output, while `autoFocus`
lives on the HTML-only `HtmlPropsOf<T>` contract matching `HTMLAttributes<T>`
(and is excluded from `SvgProps`, which extends `DomPropsOf<SvgElement>` to
match `SVGAttributes<T>`).
When Haxe lifts a props carrier into a temporary before an effectful nested
child, TypeScript output preserves string literal carrier values with
`as const` so closed React literal unions such as `type="button"` do not widen
to `string`. Passing a string, an anchor-only callback, a non-button member
such as `element.select()`, or another incompatible target fails during Haxe
checking before output. The closed schema also models React ref objects, an
explicit `ref={null}`, and React 19's optional callback cleanup result.
Omission, JavaScript `undefined`, and an authored `null` remain separate facts
even though Haxe normally represents optional fields with an outer `Null`.

The remaining HTML tags use the safe common `HTMLElement` boundary, while SVG
tags use the separate `SVGElement` boundary. A callback accepting one of these
broader family types is safe for every tag in that family; it does not pretend
that a `<li>` is an input or that an SVG node is an HTML element. Object refs
are accepted when their element type matches the tag schema's boundary. More
tag-specific facades should be added only with a concrete authoring case and a
focused fixture.

In TSX and JSX, the authored `ref={...}` stays ordinary markup. Typed
`createElement` uses `ComponentPropsWithRef<"input">` for this intrinsic (and
`ComponentPropsWithRef<typeof Component>` for component values), so strict
React declarations verify the same property independently. Classic JavaScript
passes the callback unchanged. No wrapper component, ref adapter, or runtime
class is generated.

This capability was added after an accessible headless drag-and-drop Hook in
NextJsHx returned callback refs that HXX could not attach to native elements.
The fix is deliberately React-generic: the intrinsic schema and browser
element identity relationship contain no package or downstream framework
knowledge.

Default React event contracts retain their element parameter. For example, an
`<input>` callback contextually receives
`genes.react.ChangeEvent<js.html.InputElement>`, so the complete standard Haxe
DOM surface—including methods such as `setSelectionRange`—is checked before
output exists and is emitted as React's canonical
`ChangeEvent<HTMLInputElement>`. Anchor events similarly retain
`js.html.AnchorElement`/`HTMLAnchorElement`. Genes' focused compatibility
facades provide stable schema identities, while contextual inline callbacks are
projected to those complete standard externs. Genes does not publish browser
typedef modules merely because Haxe loaded them while resolving an ambient
extern: a type-only module must be named by emitted syntax or explicitly
exported before it becomes reachable. Existing annotated handlers may name the
standard DOM extern directly. HXX compares compiler-owned browser identities
rather than a printed type string. A callback may intentionally
omit supplied event parameters or return a value when the consumer expects
`Void`, matching JavaScript/TypeScript callback subtyping. The reverse is not
safe: a callback that requires an argument cannot fill a contract whose caller
may omit that argument. Declared parameters are checked contravariantly, and
incompatible event targets fail in Haxe even when their extern wrappers have no
runtime fields. HXX still rejects weak callback parameters and observable
return values. It ignores only a result paired with an expected `Void`, because
the caller has explicitly promised not to read that result; this lets an event
handler start a typed async boundary without exposing the boundary value as a
component property.

Contravariance also applies inside the reviewed React event wrappers. An
anchor click supplies `MouseEvent<AnchorElement>`, so all of these handlers are
safe: the exact type, `MouseEvent<DomElement>`,
`SyntheticEvent<AnchorElement>`, and `SyntheticEvent<DomElement>`. Each handler
can receive every value the anchor property may send. The reverse directions
remain errors: a generic DOM event cannot satisfy a handler that requires an
anchor, and a generic synthetic event cannot satisfy one that requires a mouse
event. Sibling event families and sibling element targets are unrelated. HXX
uses the typed event and element inheritance graphs plus its explicit mapping
between Genes' small facades and Haxe's standard DOM externs; it never guesses
from generated TypeScript names or the fields present on an empty extern.

`yarn test:hxx-event-variance` owns this boundary. It exercises broader event
families, browser and ordinary Haxe target inheritance, narrow/sibling
rejection, canonical TypeScript 5/6/7 output, both runtimes, and failed-build
rollback.

## List items need a key

React matches the items of an array between two renders by their `key`. When
an item has no key, React prints "Each child in a list should have a unique
key prop" in the browser console, and it can give one item's state and DOM
node to another item when the list is reordered or filtered. TypeScript
projects find this before they run, with the `react/jsx-key` lint rule. Genes
finds it while Haxe compiles:

```haxe
// Warning GTS-REACT-KEY-001 at `li` (an error with
// -D genes.react.list_keys=error).
return <ul>{todos.map(todo -> <li>{todo.title}</li>)}</ul>;

// Accepted.
return <ul>{todos.map(todo -> <li key={todo.id}>{todo.title}</li>)}</ul>;
```

The diagnostic points at the tag of the element (or at the whole fragment). It
reports an authored HXX element or fragment that Haxe stores in an `Array`:

- an item of an array literal, `[<li key="a">A</li>, <li key="b">B</li>]`;
- a value given to `Array.push` or `Array.unshift`;
- a value of an array comprehension, `[for (todo in todos) <li ... />]`,
  including the last expression of a block and both branches of an `if`;
- the result of a function literal given to `Array.map`, `Lambda.map`, or
  `genes.js.ArrayCallbacks.mapWithIndex`, including each `if`, `?:`, and
  `switch` branch that it returns;
- the value of an indexed write, `items[index] = <li ... />`.

A component element needs a key in the same way as a host element such as
`<li>`. The `<>...</>` shorthand cannot carry a key, so a list item that is a
group of elements needs the named form, for example React's `Fragment`
imported with `@:jsRequire("react", "Fragment")` and written as
`<Fragment key={todo.id}>...</Fragment>`. A key may also arrive through a
spread whose type declares `key`, because React reads it there. React 19's
automatic JSX runtime still warns about a key inside a spread, so prefer a
direct `key={...}` attribute.

Elements that are not list items never need a key: fixed children such as
`<ul><li>One</li><li>Two</li></ul>`, a single child `{<span />}`, a
conditional child `{ready ? <A /> : <B />}`, an element in a property, and an
element kept in a local and rendered once. The check does not follow an
element through a local before it reaches the array, or a callback given by
name (`todos.map(renderRow)`); React's runtime warning still covers those. It
reads only markup written as HXX; the low-level markers that ts2hx emits keep
the behavior of the TSX they came from.

The default severity is a warning: the build reports every missing key and
continues. Unlike the other HXX checks, this one arrived after projects had
already built lists, and a missing key is a React runtime warning rather than
a type error, so upgrading Genes does not fail a build that worked before.
A project that wants the compile-time guarantee that `react/jsx-key` gives a
TypeScript project opts into an error:

```hxml
# Fail the build at the first list item without a key.
-D genes.react.list_keys=error

# Do not check list keys (for example, for a JSX runtime without keys).
-D genes.react.list_keys=off
```

`warning` names the default explicitly. Any other value stops the build with
`GTS-REACT-KEY-002`. Because an error stops the build at the first item, a
project that adopts `error` can build once with the default first to see
every missing key at once.

On a Haxe compilation server, the check reads a module only in a request in
which Haxe types it (after the module or a module that it uses changed). An
unchanged module passed the same check when Haxe last typed it, so with
`error` a warm build fails exactly when a cold build fails. A warning for an
unchanged module is not shown again on the next warm request; a cold build
or an edit of the module shows it again.

Genes' `extraParams.hxml` runs this check inside the React audit,
`genes.react.ReactDiagnosticsMacro`, which also checks Hook placement, render
purity, and component signatures. A project can leave that audit out, for
example a framework that replaces the Hook and component rules with its own.
Without the audit, Genes does not check list keys and does not read
`-D genes.react.list_keys`. Such a project installs the list-key check alone:

```hxml
--macro genes.react.ReactListKeysMacro.install()
```

The standalone pass and the audit share one implementation. The pass reads
the same define, reports `GTS-REACT-KEY-001` at the same span, rejects an
unknown severity with `GTS-REACT-KEY-002`, and behaves the same on a
compilation server. A build that installs both, in either order, reports each
item once: the audit checks the lists in its own walk, and the standalone pass
does nothing.

`yarn test:react-hooks` owns this check. Every unkeyed form above reports its
own line and tag, React's development renderer confirms that it warns for each
of those lists and for none of the keyed lists and single children, and a
warm-server sequence proves the behavior described above. The same test
builds the fixtures without the audit and proves the standalone pass in every
severity, on a warm server, and together with the audit.

## React 19 form actions

React 19 accepts either a URL or a function on `<form action>`,
`<button formAction>`, and `<input formAction>`. The function receives exactly
one browser `FormData` value and may return `Void` or `Promise<Void>`. Genes
models that complete union in the intrinsic schema, so Haxe validates the
action before TSX or `createElement` output exists:

```haxe
static function save(data: js.html.FormData): js.lib.Promise<Void> {
  data.has("title");
  return js.lib.Promise.resolve();
}

final form = <form action={save}></form>;
final alternate = <button formAction={save}>Save</button>;
```

String actions remain valid:

```haxe
final form = <form action="/search"></form>;
```

The callback result is one function returning a closed union—not a union of
separate functions. This distinction ensures that an invalid
`Promise<String>` result cannot be accepted by the ordinary rule that permits
callers to ignore a synchronous callback result. Wrong parameter types, extra
required parameters, and structurally similar but unrelated host facades fail
with `GTS-HXX-PROP-002` at the authored attribute.

Sometimes a library needs a focused facade for a browser global whose Haxe
standard-library declaration is older or broader. Such an extern can declare
the same native host identity explicitly:

```haxe
@:native("FormData")
@:ts.type("globalThis.FormData")
extern class PreciseFormData {
  function has(name: String): Bool;
}
```

Two extern classes with the same literal global `@:native` name and no
`@:jsRequire` are treated as views of the same host type. Generic arguments
remain invariant. Matching method names alone do not establish identity, and a
different native global such as `URLSearchParams` remains incompatible. This
rule is framework-neutral and never compares generated TypeScript strings.

This support was added after a Next.js Server Function form—valid under React
19—failed early in HXX because the bundled intrinsic schema still allowed only
a string action. The implementation remains a general React/host-extern
capability; it contains no Next.js-specific behavior. See React's official
[`<form>` reference](https://react.dev/reference/react-dom/components/form).

Renderable children include the closed `genes.react.OneOf*` carriers and
standard `haxe.extern.EitherType` unions. Domain abstracts backed by a React
scalar remain renderable without erasing their Haxe identity.

Keep `tsc --noEmit` and strict React typings in CI for `.tsx`/`.ts`. They prove
that Haxe-derived output still matches the real consumer ecosystem, but an
invalid HXX program must already have failed in Haxe.

### Negative Haxe evidence

Negative fixtures compile one invalid HXX operation at a time and assert its
stable source-positioned diagnostic. For example:

```haxe
final bad = <Button label={123} />;
// [GTS-HXX-PROP-002] component `Button` property `label` expects `String`
// but received `Int`.
```

The repository covers tag typos, component identity/return types, missing,
extra, duplicate and wrong props, unsafe keys, weak schemas and nested values,
nullable-to-required assignments, handler target/optionality, required and
unexpected children, non-renderable children, and invalid spreads before any
TypeScript lane runs. The focused diagnostic-range gate checks the exact
authored start and end columns for representative tag, property value, spread,
nested-child, and provider-metadata failures—not merely the source filename or
line. It runs on the supported Haxe release and the configured Haxe preview,
and each failed compile must leave the output transaction empty. Positive
alias, generic, inherited-interface, wrapper, nullable, recursive, prefix,
custom-provider, packed-release, and runtime fixtures run beside the negative
controls. A separate carrier-ownership fixture rejects post-construction
prop/child mutation, including mutation through a marker-bound alias, with
`GTS-JSX-INTENT-010` while retaining the last committed output. Provider
coverage is explicit and extensible; it is not a claim that every third-party
JSX namespace is built in.

### Style objects

`style` takes every property of React's own `CSSProperties` type, with vendor
names such as `WebkitLineClamp`:

```haxe
<div style={{boxShadow: "0 1px 2px rgba(0, 0, 0, 0.2)", lineHeight: 1.5}}>card</div>
```

The type is `genes.react.CSSProperties`, and it stays closed. A misspelled name,
or a number for a property that takes only text, fails in Haxe with
`GTS-HXX-PROP-002`. Haxe does not check keyword values, such as those of
`flexDirection`; TypeScript does.

The rule for names applies to every prop that declares its fields, not only to
`style`. An object literal with a name that the prop does not declare fails, also
inside a nested object or a list. Three cases are not checked: a type parameter,
because the literal itself gives it its fields; a union such as
`EitherType<Meta, String>`; and an object that comes from a variable, when the
name is not a Haxe identifier.

CSS custom properties such as `--accent` are rejected, as in React's type. Set a
fixed value in a stylesheet and select it with `className`. There is no typed way
yet to set a different value on each element.

A component can pass a required style on:

```haxe
static function Card(props: {final style: CSSProperties;}): Element
  return <div style={props.style}>card</div>;
```

Haxe reads an optional style as "style or `null`", and React does not accept
`null`. Mark the field with `@:ts.optional` and pass it on with a spread:

```haxe
typedef CardProps = {
  @:optional @:ts.optional final style: CSSProperties;
}

static function Card(props: CardProps): Element
  return <div {...props}>card</div>;
```

A typed `CSSProperties` value also works outside markup, including properties
that take either text or a number such as `width` or `opacity`:

```haxe
final card: CSSProperties = {position: "absolute", width: "100%", opacity: 0.5};
```

Because `NumberLike` (`OneOf3<String, Int, Float>`) accepts implicit `from`
conversions without `to` conversions, text, integers, and floats assign cleanly
without a runtime wrapper or cast while narrowing stays explicit.

`src/genes/react/CSSProperties.hx` is generated from the installed
`@types/react` and from `csstype`, where React takes its property list. After an
update of either package, run `yarn generate:css-properties` and review the
change. `yarn test:genes-ts` fails while they do not match.

### Native details disclosures

Use the optional Boolean `open` property to control a native disclosure:

```haxe
final expanded = <details open={true}><summary>Items</summary>Content</details>;
final collapsed = <details open={false}><summary>Items</summary>Content</details>;
final browserDefault = <details><summary>Items</summary>Content</details>;
```

Previously HXX rejected `open` on `details`. The element-specific property
contract now accepts a Boolean before generation. A string such as `open="yes"`
remains invalid, and unrelated elements such as `div` do not gain this property.
React renders true as the native Boolean attribute and omits it for false or
absence. All four JSX/createElement profiles share this check and runtime proof.
This addition does not introduce details-specific event or ref APIs.

Run `yarn test:focus -- hxx-tsx` to verify strict generated types, React rendering,
and rejected property values.

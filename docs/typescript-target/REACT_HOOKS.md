# React Hook authoring

genes provides a framework-neutral React authoring layer under `genes.react`.
It is usable by ordinary Haxe React applications, Gutenberg integrations, and
frameworks that compile through genes. It does not know about Next.js routes,
Server Components, or any other host convention.

## Why this layer exists

React's native API is intentionally JavaScript-shaped:

- `useState` accepts either a value or a lazy initializer;
- its dispatcher accepts either a replacement or an updater;
- Hook dependencies are ordinary arrays;
- React and its lint identify components and custom Hooks from real module
  functions and naming/placement rules.

Those shapes are faithful at an extern boundary, but Haxe can express the
author's intent more precisely. The semantic layer separates the ambiguous
operations and rejects locally provable Rule-of-Hooks errors before output.
Generated code still imports and calls the real React functions directly.

## State, context, refs, effects, and dependencies

```haxe
import genes.react.React.deps;
import genes.react.React.useMemo;
import genes.react.React.useState;

@:genes.reactHook
function useCounter(initial:Int):Int {
  final state = useState(initial);
  final value = state.value;
  final doubled = useMemo(
    () -> value * 2,
    deps(value)
  );

  state.set(4);                  // replace
  state.update(old -> old + 1); // update
  return doubled;
}
```

`useState(value)` rejects a static type that may be callable, because
React would execute it as a lazy initializer. Use
`useStateLazy(() -> value)` for deliberate lazy initialization and use
the semantic `State.set` method to store a callable value safely.

React calls any function given to its state setter as an updater. So when the
new value may be a function, `State.set(next)` wraps it in a constant updater
through the internal `StateRuntime.replaceCallable` helper:

```haxe
typedef LabelFormatter = String->String;

final formatter = useStateLazy(() -> initial);
formatter.set(next); // next: LabelFormatter
```

```ts
const [formatter, setFormatter] = useState<LabelFormatter>(function () {
	return initial;
});
StateRuntime_Fields_.replaceCallable<LabelFormatter>(setFormatter, next);
```

The explicit `<LabelFormatter>` is required. `setFormatter` has React's own
`Dispatch<SetStateAction<LabelFormatter>>` type, and `SetStateAction<T>` is
`T | ((prevState: T) => T)`. When `T` is a function type with one or more
parameters, also when it is nullable, TypeScript can match the updater member
and infer `string`, and strict TypeScript then rejects the call with TS2345.
Zero-parameter function types such as `() => void` infer correctly. Genes
prints the same State type that it prints on `useState<T>`, so TypeScript does
not have to infer it. A State local that
stays a tuple (for example, one passed to another function) keeps the call
`replaceCallable(state[1], next)` without a type argument. That dispatcher has
genes' own `SetStateAction` alias, from which TypeScript reads `T` when the
State and the replacement have the same type. A nullable function-valued State
on that path is not covered by a fixture yet (genes-igbu).
Classic JavaScript and JSX output emit the same call without type syntax. The
React Hooks fixture checks strict `tsc` and runs the stored function through
React's server renderer to prove that React never calls it as an updater.

`deps(...)` is compile-time packaging. It must appear directly in
`useMemo`, `useCallback`, or `useEffect`; genes emits one inline,
constant-length dependency array. Every dependency must have a closed,
resolved Haxe type.

Common React boundaries use the same direct-import design:

```haxe
import genes.react.Context;
import genes.react.React.deps;
import genes.react.React.createContext;
import genes.react.React.useContext;
import genes.react.React.useEffect;
import genes.react.React.useRef;

final Theme:Context<String> = createContext("light");

@:genes.reactHook
function useButtonTheme():String {
  final theme = useContext(Theme);
  final button = useRef((null : Null<js.html.ButtonElement>));

  useEffect(() -> {
    final element = button.current;
    if (element != null) element.setAttribute("data-theme", theme);
  }, deps(button, theme));

  return theme;
}
```

`Context<Value>` and `RefObject<Value>` retain the selected value/element types
and emit React's canonical TypeScript types. `useEffect` accepts a
zero-argument callback returning either `Void` or one `Void->Void` cleanup
callback; any other return fails with `GTS-REACT-EFFECT-001`. These APIs add no
context, ref, or effect wrapper at runtime.

Empty-array state also retains the Haxe-selected element type:

```haxe
final items = useState(([] : Array<Item>));
```

Genes emits `useState<Item[]>([])` so TypeScript does not independently infer
the narrower `never[]`.

A local `State<T>` also selects the exact React state value type. This matters
when the initializer is narrower than the state values that the Hook accepts:

```haxe
final cat:Cat = makeCat();
final dog:Dog = makeDog();
final animal:State<Animal> = useStateLazy(() -> cat);
animal.set(dog);
```

Genes emits `useState<Animal>(() => cat)` in TypeScript and TSX. TypeScript
therefore does not infer `Cat` and reject the later `Dog` replacement. The
classic JavaScript and JSX profiles emit `useState(() => cat)` with no type
syntax. An unannotated local still uses its inferred Haxe type, such as `Cat`.
Transparent typedef aliases of `State<T>` use the same exact underlying `T`.

The local type is also the authority for a generic enum initializer. A
`State<Choice<Int, String>>` local emits
`useState<Choice<number, string>>(Choice.Left<number, string>(1))`. Genes waits
until Haxe has closed both enum parameters before it prints this witness.

When a dependency is a computed expression or an allocation-free tuple
projection such as `state.value`, give the `useMemo` calculation one parameter
for each dependency:

```haxe
final summary = useMemo(
  (current, normalizedLabel) -> '$normalizedLabel:${current * 2}',
  deps(state.value, label.toUpperCase())
);
```

Genes evaluates each dependency expression exactly once, assigns it to the
corresponding typed render-local name, and uses that same name in both the
zero-argument React calculation and its dependency array. This preserves
evaluation order while making the relationship visible to React's official
lint. A computed dependency used by a zero-argument calculation fails with
`GTS-REACT-DEPS-002` rather than emitting analyzer-hostile code. Parameter
arity, exact annotated types, optional/default/rest forms, and named recursive
functions are also checked before output.

`useOptimistic` returns an allocation-free `Optimistic<State, Action>`
view with `value` and `apply(action)`.

## Ids, external stores, action state, and Suspense

These four React items have no ambiguous JavaScript shape to fix, so Genes
binds them almost directly. They still join the same Hook placement checks,
and each one has an exact Haxe type:

```haxe
import genes.react.Element;
import genes.react.JSX.*;
import genes.react.React.useActionState;
import genes.react.React.useId;
import genes.react.React.useSyncExternalStore;
import genes.react.Suspense;

typedef Signup = {
  final message:String;
}

function save(previous:Signup, form:js.html.FormData):js.lib.Promise<Signup> {
  return js.lib.Promise.resolve({message: "Welcome"});
}

@:genes.reactComponent
function SignupForm():Element {
  final emailId = useId();
  final visitors = useSyncExternalStore(subscribe, readCount, readServerCount);
  final signup = useActionState(save, {message: "Hello"});
  return <form action={signup.dispatch}>
    <label htmlFor={emailId}>Email</label>
    <input id={emailId} name="email" />
    <button disabled={signup.pending}>Join</button>
    <p>{signup.state.message}, {visitors} visitors</p>
  </form>;
}

@:genes.reactComponent
function SignupPage():Element {
  return <Suspense fallback={<p>Loading</p>}><SignupForm /></Suspense>;
}
```

- `useId()` returns a `String` that is the same on the server and in the
  browser. Use it to connect a label to an input, not as a list `key`.
- `useSyncExternalStore(subscribe, getSnapshot, ?getServerSnapshot)` reads a
  value that lives outside React and returns the snapshot's exact type.
  `getSnapshot` must return the same value until the store changes. Leave out
  `getServerSnapshot` only when the component never renders on a server: Genes
  then leaves the argument out of the generated call (it never passes `null`),
  and React reports `Missing getServerSnapshot` if a server renders it anyway.
- `useActionState(action, initialState, ?permalink)` returns an
  `ActionState<State, Payload>` view with three named properties: `state`,
  `dispatch`, and `pending`. The action takes the previous state and one
  payload, and returns the next state either at once or as a
  `js.lib.Promise`. Use the resolved value as the initial and stored state.
  For example, an action can return `Promise<Int>` for an initial `0`.
  A promise as the initial state itself is outside this binding's tested
  contract. Like `State` and `Optimistic`, the view erases to React's
  own `[state, dispatch, isPending]` array, so it creates no object. Today
  each property reads its array position (`signup[1]`); unlike `State`, Genes
  does not yet rewrite the local into a destructuring declaration. An action
  with no payload (`dispatch()`) is not supported yet.
- `Suspense` is React's own component. HXX checks its properties against
  `SuspenseProps`: optional `children` and `fallback` of type `Node` (React's
  `ReactNode`), and an optional `name` string. You can omit `name` or pass
  `Undefinable<String>`. A literal `null` fails with `GTS-HXX-PROP-002`.
  Generated TypeScript uses React's own `SuspenseProps` type.

The generated TypeScript calls React directly:

```ts
import {useId, useSyncExternalStore, useActionState, Suspense} from "react";

const emailId: string = useId();
const signup: UseActionStateResult<Signup, FormData> =
  useActionState(save, {"message": "Hello"});
```

A Hook call in a callback, a branch, or an ordinary function fails with
`GTS-REACT-HOOK-001` or `GTS-REACT-HOOK-002`, as for the other Hooks. An
unknown or wrongly typed `Suspense` property fails with `GTS-HXX-PROP-001` or
`GTS-HXX-PROP-002`. An initial state whose type differs from the action's
state type is an ordinary Haxe type error.

## Components and custom Hooks

Use module-level functions for ordinary components and Hooks. Named imports
mirror idiomatic React TypeScript, keep call sites concise, and avoid a
redundant all-static Haxe class:

```haxe
import genes.react.React.useState;

@:genes.reactComponent
function Counter(props:CounterProps):Element {
  final count = useState(props.initial);
  return <button onClick={() -> count.update(value -> value + 1)}>
    Count {count.value}
  </button>;
}

@:genes.reactHook
function useCounter(initial:Int):State<Int> {
  return useState(initial);
}
```

For a module whose main job is one component, give the file and function the
same name. Haxe keeps the module path and the function field distinct, so this
is valid and gives both languages the name a reader expects:

```haxe
// views/WorldArchive.hx
package views;

import genes.react.Element;
import genes.react.JSX.*;

typedef WorldArchiveProps = {
  final bundleName:String;
}

@:genes.reactComponent
function WorldArchive(props:WorldArchiveProps):Element {
  return <article>{props.bundleName}</article>;
}
```

Import the function from the module, then use it as an ordinary HXX component:

```haxe
import views.WorldArchive.WorldArchive;

return <WorldArchive bundleName="Bedrock" />;
```

When the local name is already occupied, alias the function at the Haxe import
boundary:

```haxe
import views.WorldArchive.WorldArchive as WorldArchiveView;

return <WorldArchiveView bundleName="Bedrock" />;
```

Both imports select the same generated ESM binding. The direct generated TSX
shape is:

```tsx
export function WorldArchive(
  props: WorldArchiveProps,
): JSX.Element {
  return <article>{props.bundleName}</article>;
}
```

Genes does not emit a holder class, a static assignment bridge, or Haxe class
registration for a disposable module owner. The component remains removable
by Haxe dead-code elimination when nothing references it. A conservative
unused `genes.Register` import may still appear in some direct-function
modules; the framework-neutral helper-import planner is tracked separately and
does not change component identity or runtime behavior.

The annotations are compile-time contracts:

- `@:genes.reactComponent` requires an uppercase module function or public
  static method; a variable that stores a function value is not a function
  declaration and cannot receive analyzer-visible module-function lowering;
- an ordinary component accepts zero arguments or one ordinary props argument
  and returns the exact `genes.react.Element` contract, an element subtype, or
  `Null<Element>` when it may intentionally render nothing; this does not admit
  the broader `Node` child algebra; a rest parameter would become a variadic
  JavaScript function rather than React's one-props-value component shape, so
  Genes rejects it;
- `@:genes.reactHook` requires a `use...` module function or public static
  method;
- genes derives `@:genes.moduleFunction` internally, so React's analyzers see a
  genuine named module function;
- reviewed Hooks may run only at the top level of a marked component or Hook;
- conditionals, loops, nested callbacks, `try`/`catch`, and calls after a
  conditional early return fail at the Haxe source span;
- known render-time mutations and non-idempotent calls receive focused
  diagnostics.

Imported Hook externs may use `@:genes.reactHook` to join the same placement
contract. Names alone never classify an ordinary function as a Hook.

An existing static method remains supported when the class has a real job:
class identity, an interface, inheritance, stateful construction, required
metadata, or an exact host export contract. Do not add a class merely to hold
static React functions.

The ordinary component marker intentionally does not accept a second legacy
context/ref argument or a promise return. `forwardRef`, async/server
components, and other React callable roles need separate typed contracts so
Genes does not silently claim that every callable shape has the same Hook and
analyzer rules.

Inline markup is a build-profile capability, not another component role.
TypeScript profiles enable it automatically. Classic JSX and JavaScript
profiles enable `genes.react.inline_markup` in HXML so the same `.hx` source
works unchanged. Do not add `@:jsx_inline_markup` to an ordinary TSX component,
and do not add `@:genes.moduleFunction` beside `@:genes.reactComponent`.

## Generated behavior

When every typed use of a local State is `value`, `set`, or `update`, Genes
emits React's native value and dispatcher bindings:

```ts
import { useState, useMemo } from "react";

export function useCounter(initial: number): number {
  const [state, setState] = useState<number>(initial);
  const value = state;
  setState(4);
  setState(old => old + 1);
  return useMemo(() => value * 2, [value]);
}
```

Value-only state emits `[state]`. Setter-only state emits `[, setState]`.
Generated setter names use the same scope and collision plan as Haxe locals.

Projection requires exact compiler-owned `useState` provenance and a complete
typed use inventory. Genes keeps `UseStateResult<T>` and tuple indices when the
whole State is returned, passed, stored, aliased, cast, compared, reflected,
placed in `deps(...)`, or widened to `Dynamic`. Genes also keeps the indexed
form when arbitrary target syntax is visible from the State binding's lexical
scope, because that text can name the State or another runtime value without
typed identity. An opaque sibling function does not affect an independent
State. A custom Hook that returns `State<T>` also keeps the honest representation.
Classic output before ES2015 keeps the indexed form because that syntax level
cannot represent destructuring.

There is no alternate Hook runtime, tuple wrapper, dispatcher registry, or
framework adapter. TypeScript/TSX and classic JavaScript use the same canonical
React module identity and evaluation order.

A module containing only selected module functions omits Haxe's synthetic
module-field owner. If the module also declares an ordinary runtime field or an
initializer with side effects, Genes keeps the owner because removing it would
change the Haxe program. The React function remains a genuine named export in
either case, so React's official analyzers inspect the real body directly.

## Verification

Run the focused dual-profile contract:

```bash
yarn test:react-hooks
```

It compiles typed TypeScript, TSX, classic JavaScript, and source JSX. The gate
checks strict TypeScript 5, 6, and 7, declarations, direct React imports, React
server rendering, official Hook lint, deterministic names, and source maps. It
also checks safe State projections and whole-State fallbacks. The fixture
includes an ordinary React component and a Gutenberg-shaped block editor with
no framework-specific compiler knowledge. `Signup.hx` is a framework-neutral
signup page for `useId`, `useSyncExternalStore`, `useActionState`, and
`Suspense`; `runtime.mjs` renders it with `react-dom/server`, including the
Suspense fallback, and `SignupNegative.hx` holds the failing cases.

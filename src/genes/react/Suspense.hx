package genes.react;

/**
 * Properties of React's `Suspense` boundary.
 *
 * All three are optional, as in React. `@:ts.type` prints React's own
 * `SuspenseProps` type when generated TypeScript names this typedef, so no
 * copy of the type is emitted. Haxe and HXX still check the fields below.
 */
@:ts.type("import('react').SuspenseProps")
typedef SuspenseProps = {
  /** What to render when nothing inside the boundary is loading. */
  final ?children: Node;

  /** What to render while something inside the boundary is loading. */
  final ?fallback: Node;

  /** DevTools label. React's types allow omission or undefined and exclude null. */
  @:ts.optional final ?name: String;
}

/**
 * React's `Suspense` boundary, for HXX markup.
 *
 * Why: a component that waits for data or code can "suspend". React then
 * shows the nearest `Suspense` boundary's `fallback` until the content is
 * ready.
 *
 * What: `<Suspense fallback={<p>Loading</p>}>...</Suspense>` checks its
 * properties against `SuspenseProps` in Haxe, so an unknown property or a
 * wrong type fails before any TypeScript or JavaScript is written.
 *
 * How: `@:jsRequire` emits `import {Suspense} from "react"`, and
 * `@:genes.jsxComponentProps` names the property contract for the HXX
 * checker. The extern class only names React's component; it creates no
 * class and no wrapper.
 */
@:jsRequire("react", "Suspense")
@:genes.jsxComponentProps("genes.react.Suspense.SuspenseProps")
extern class Suspense {}

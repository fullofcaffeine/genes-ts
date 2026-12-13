package genes.react;

#if macro
import haxe.macro.Expr;
#end

/**
 * Intent-oriented React Hook surface for Haxe applications.
 *
 * These macros strengthen authoring-time contracts while lowering to direct
 * React imports. They do not introduce a React wrapper runtime.
 */
/** Creates state from a definitely eager value. */
macro function useState(initial: Expr): Expr {
  return ReactHooksMacro.useState(initial);
}

/** Creates state from a deliberately lazy initializer. */
macro function useStateLazy(initializer: Expr): Expr {
  return ReactHooksMacro.useStateLazy(initializer);
}

/** Memoizes one calculation against an inline dependency list. */
macro function useMemo(calculate: Expr, dependencies: Expr): Expr {
  return ReactHooksMacro.useMemo(calculate, dependencies);
}

/** Memoizes one callback against an inline dependency list. */
macro function useCallback(callback: Expr, dependencies: Expr): Expr {
  return ReactHooksMacro.useCallback(callback, dependencies);
}

/** Creates a typed optimistic projection and action dispatcher. */
macro function useOptimistic(passthrough: Expr, reducer: Expr): Expr {
  return ReactHooksMacro.useOptimistic(passthrough, reducer);
}

/** Creates one typed React context without a wrapper runtime. */
macro function createContext(defaultValue: Expr): Expr {
  return ReactHooksMacro.createContext(defaultValue);
}

/** Reads one typed React context at the current Hook position. */
macro function useContext(context: Expr): Expr {
  return ReactHooksMacro.useContext(context);
}

/**
 * Runs an effect against an inline dependency list.
 *
 * The callback may return either `Void` or one `Void->Void` cleanup callback.
 */
macro function useEffect(effect: Expr, dependencies: Expr): Expr {
  return ReactHooksMacro.useEffect(effect, dependencies);
}

/** Creates a mutable React ref with its nullable initial value preserved. */
macro function useRef(initial: Expr): Expr {
  return ReactHooksMacro.useRef(initial);
}

/**
 * Returns a unique `String` identifier that is the same on the server and in
 * the browser, for example to connect a `<label htmlFor>` to an `<input id>`.
 *
 * Do not use it as a list `key`; keys come from your data.
 */
macro function useId(): Expr {
  return ReactHooksMacro.useId();
}

/**
 * Reads a value from a store that lives outside React, such as a browser API
 * or a shared cache, and renders again when the store changes.
 *
 * - `subscribe(onChange)` must call `onChange` after each change and return
 *   a function that stops the subscription.
 * - `getSnapshot()` returns the current value. It must return the same value
 *   until the store changes; a new object on every call makes React render
 *   again and again.
 * - `getServerSnapshot()` returns the value for server rendering and for
 *   hydration. Leave it out only when the component never renders on a
 *   server.
 */
macro function useSyncExternalStore(subscribe: Expr, getSnapshot: Expr,
    ?getServerSnapshot: Expr): Expr {
  return ReactHooksMacro.useSyncExternalStore(subscribe, getSnapshot,
    getServerSnapshot);
}

/**
 * Keeps the result of an action as state, and returns an `ActionState` view
 * with `state`, `dispatch`, and `pending`.
 *
 * `action(previousState, payload)` returns the next state, either at once or
 * as a `Promise`. Supply the resolved state type as the initial value even
 * for an async action. Pass `dispatch` to a form's `action` property, or call it
 * inside a React Transition. `permalink` is the page URL that a form submits
 * to before JavaScript loads; it matters only with server-rendered actions.
 */
macro function useActionState(action: Expr, initialState: Expr,
    ?permalink: Expr): Expr {
  return ReactHooksMacro.useActionState(action, initialState, permalink);
}

/**
 * Packages dependencies for one semantic memo Hook.
 *
 * This marker is compile-time-only and is legal only directly inside
 * `useMemo`, `useCallback`, or `useEffect`.
 */
macro function deps(arguments: Array<Expr>): Expr {
  return ReactHooksMacro.deps(arguments);
}

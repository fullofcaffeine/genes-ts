package todo.extern;

import genes.react.Dispatch;
import genes.react.Tuple2;

/**
 * Exact positional result returned by React's `useReducer` Hook.
 */
typedef ReducerResult<S, A> = Tuple2<S, Dispatch<A>>;

/**
 * Direct binding to React's `useReducer` Hook.
 *
 * Uses `@:genes.reactHook` so Genes enforces Rule-of-Hooks placement checks
 * before output while emitting a direct `import {useReducer} from "react"`.
 */
@:jsRequire("react", "useReducer")
@:genes.reactHook
extern function useReducer<S, A>(reducer: (S, A) -> S,
  initialState: S): ReducerResult<S, A>;

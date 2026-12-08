import {Register} from "../../genes/Register"
import type {Dispatch} from "../../genes/react/Dispatch"

/**
 * Exact positional result returned by React's `useReducer` Hook.
 */
export type ReducerResult<S, A> = [S, Dispatch<A>]

export class ReactReducer_Fields_ {
	static get __name__(): string {
		return "todo.extern._ReactReducer.ReactReducer_Fields_"
	}
	get __class__(): Function {
		return ReactReducer_Fields_
	}
}
Register.setHxClass("todo.extern._ReactReducer.ReactReducer_Fields_", ReactReducer_Fields_);

//# sourceMappingURL=ReactReducer.tsx.map

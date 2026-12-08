import type {JSX} from "react"
import * as React__genes_jsx from "react"
import {createContext, useReducer, useCallback, useMemo, useContext} from "react"
import {ReactReducer_Fields_} from "../extern/ReactReducer"
import {Register} from "../../genes/Register"
import type {ReducerResult} from "../extern/ReactReducer"
import type {Dispatch} from "../../genes/react/Dispatch"

/**
 * Row spacing density for the task ledger workspace.
 */
export declare namespace WorkspaceDensity {
	export const __ename__: string;
	export type Comfortable = {_hx_index: 0, __enum__: "todo.web.WorkspaceDensity"}
	export const Comfortable: Comfortable;
	export type Compact = {_hx_index: 1, __enum__: "todo.web.WorkspaceDensity"}
	export const Compact: Compact;
	export type __Construct = typeof Comfortable | typeof Compact;
	export const __constructs__: __Construct[];
	export type __EmptyConstruct = typeof Comfortable | typeof Compact;
	export const __empty_constructs__: __EmptyConstruct[];
}

/**
 * Row spacing density for the task ledger workspace.
 */
export type WorkspaceDensity =
	| WorkspaceDensity.Comfortable
	| WorkspaceDensity.Compact
export function WorkspaceDensity() {}

Register.setHxEnum("todo.web.WorkspaceDensity", WorkspaceDensity);

Object.assign(WorkspaceDensity, {
	__ename__: "todo.web.WorkspaceDensity",
	Comfortable: {_hx_name: "Comfortable", _hx_index: 0, __enum__: "todo.web.WorkspaceDensity"},
	Compact: {_hx_name: "Compact", _hx_index: 1, __enum__: "todo.web.WorkspaceDensity"}
});

Object.assign(WorkspaceDensity, {
	__constructs__: [WorkspaceDensity.Comfortable, WorkspaceDensity.Compact],
	__empty_constructs__: [WorkspaceDensity.Comfortable, WorkspaceDensity.Compact]
});

/**
 * Typed transitions owned by the workspace reducer.
 */
export declare namespace WorkspaceAction {
	export const __ename__: string;
	export type ToggleDensity = {_hx_index: 0, __enum__: "todo.web.WorkspaceAction"}
	export const ToggleDensity: ToggleDensity;
	export type Announce = {_hx_index: 1, message: string, __enum__: "todo.web.WorkspaceAction"}
	export const Announce: (message: string) => WorkspaceAction;
	export type DismissNotice = {_hx_index: 2, __enum__: "todo.web.WorkspaceAction"}
	export const DismissNotice: DismissNotice;
	export type __Construct = typeof ToggleDensity | typeof Announce | typeof DismissNotice;
	export const __constructs__: __Construct[];
	export type __EmptyConstruct = typeof ToggleDensity | typeof DismissNotice;
	export const __empty_constructs__: __EmptyConstruct[];
}

/**
 * Typed transitions owned by the workspace reducer.
 */
export type WorkspaceAction =
	| WorkspaceAction.ToggleDensity
	| WorkspaceAction.Announce
	| WorkspaceAction.DismissNotice
export function WorkspaceAction() {}

Register.setHxEnum("todo.web.WorkspaceAction", WorkspaceAction);

Object.assign(WorkspaceAction, {
	__ename__: "todo.web.WorkspaceAction",
	ToggleDensity: {_hx_name: "ToggleDensity", _hx_index: 0, __enum__: "todo.web.WorkspaceAction"},
	Announce: Object.assign((message: string) => ({_hx_index: 1, __enum__: "todo.web.WorkspaceAction", "message": message}), {_hx_name: "Announce", __params__: ["message"]}),
	DismissNotice: {_hx_name: "DismissNotice", _hx_index: 2, __enum__: "todo.web.WorkspaceAction"}
});

Object.assign(WorkspaceAction, {
	__constructs__: [WorkspaceAction.ToggleDensity, WorkspaceAction.Announce, WorkspaceAction.DismissNotice],
	__empty_constructs__: [WorkspaceAction.ToggleDensity, WorkspaceAction.DismissNotice]
});

export type WorkspaceState = {
	density: WorkspaceDensity,
	notice: string | null
}

export type WorkspaceContextValue = {
	announce: (arg0: string) => void,
	density: WorkspaceDensity,
	dismissNotice: () => void,
	notice: string | null,
	toggleDensity: () => void
}

export type WorkspaceProviderProps = {
	children: JSX.Element
}

export function WorkspaceProvider(props: WorkspaceProviderProps): JSX.Element {
	const initial: WorkspaceState = {"density": WorkspaceDensity.Comfortable, "notice": null};
	const reducerState: ReducerResult<WorkspaceState, WorkspaceAction> = useReducer(WorkspaceContext_Fields_.reduceWorkspace, initial);
	const state: WorkspaceState = reducerState[0];
	const dispatch: Dispatch<WorkspaceAction> = reducerState[1];
	const toggleDensity: (() => void) = useCallback(function () {
		dispatch(WorkspaceAction.ToggleDensity);
	}, [dispatch]);
	const announce: ((arg0: string) => void) = useCallback(function (message: string) {
		dispatch(WorkspaceAction.Announce(message));
	}, [dispatch]);
	const dismissNotice: (() => void) = useCallback(function () {
		dispatch(WorkspaceAction.DismissNotice);
	}, [dispatch]);
	const currentState: WorkspaceState = state;
	const onToggle: (() => void) = toggleDensity;
	const onAnnounce: ((arg0: string) => void) = announce;
	const onDismiss: (() => void) = dismissNotice;
	const value: WorkspaceContextValue = useMemo(function () {
		return {"density": currentState.density, "notice": currentState.notice, "toggleDensity": onToggle, "announce": onAnnounce, "dismissNotice": onDismiss};
	}, [currentState, onToggle, onAnnounce, onDismiss]);
	return React__genes_jsx.createElement(WorkspaceContext_Fields_.WorkspaceContext.Provider, ({value: value} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof WorkspaceContext_Fields_.WorkspaceContext.Provider> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), props.children);
}
export function useWorkspace(): WorkspaceContextValue {
	return useContext(WorkspaceContext_Fields_.WorkspaceContext);
}
export class WorkspaceContext_Fields_ {
	declare static defaultWorkspaceValue: WorkspaceContextValue;
	declare static WorkspaceContext: import('react').Context<WorkspaceContextValue>;
	static defaultNoop(): void {
	}
	static defaultAnnounce(_: string): void {
	}
	static reduceWorkspace(state: WorkspaceState, action: WorkspaceAction): WorkspaceState {
		switch (action._hx_index) {
			case 0: {
				let tmp: WorkspaceDensity;
				switch (state.density._hx_index) {
					case 0: {
						tmp = WorkspaceDensity.Compact;
						break;
					}
					case 1: {
						tmp = WorkspaceDensity.Comfortable;
						break;
					}
				};
				return {"density": tmp, "notice": state.notice};
				break;
			}
			case 1: {
				const message: string = action.message;
				return {"density": state.density, "notice": message};
				break;
			}
			case 2: {
				return {"density": state.density, "notice": null};
				break;
			}
			default: {
				throw "unreachable";
			}
		};
	}
	static densityAttribute(density: WorkspaceDensity): string {
		switch (density._hx_index) {
			case 0: {
				return "comfortable";
				break;
			}
			case 1: {
				return "compact";
				break;
			}
			default: {
				throw "unreachable";
			}
		};
	}
	static densityLabel(density: WorkspaceDensity): string {
		switch (density._hx_index) {
			case 0: {
				return "Comfortable";
				break;
			}
			case 1: {
				return "Compact";
				break;
			}
			default: {
				throw "unreachable";
			}
		};
	}
	static WorkspaceProvider(props: WorkspaceProviderProps): JSX.Element;
	static WorkspaceProvider(): never {
		throw this;
	}
	static useWorkspace(): WorkspaceContextValue;
	static useWorkspace(): never {
		throw this;
	}
	static get __name__(): string {
		return "todo.web._WorkspaceContext.WorkspaceContext_Fields_"
	}
	get __class__(): Function {
		return WorkspaceContext_Fields_
	}
}
WorkspaceContext_Fields_.WorkspaceProvider = WorkspaceProvider;
WorkspaceContext_Fields_.useWorkspace = useWorkspace;
Register.setHxClass("todo.web._WorkspaceContext.WorkspaceContext_Fields_", WorkspaceContext_Fields_);


WorkspaceContext_Fields_.defaultWorkspaceValue = {"density": WorkspaceDensity.Comfortable, "notice": null, "toggleDensity": WorkspaceContext_Fields_.defaultNoop, "announce": WorkspaceContext_Fields_.defaultAnnounce, "dismissNotice": WorkspaceContext_Fields_.defaultNoop}
WorkspaceContext_Fields_.WorkspaceContext = createContext(WorkspaceContext_Fields_.defaultWorkspaceValue)
export const WorkspaceContext = WorkspaceContext_Fields_.WorkspaceContext
export const reduceWorkspace = WorkspaceContext_Fields_.reduceWorkspace
export const densityAttribute = WorkspaceContext_Fields_.densityAttribute
export const densityLabel = WorkspaceContext_Fields_.densityLabel

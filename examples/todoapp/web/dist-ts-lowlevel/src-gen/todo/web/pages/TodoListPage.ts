import type {JSX} from "react"
import * as React__genes_jsx from "react"
import {useRef, useState, useEffect, useCallback, useMemo} from "react"
import __genes_import_PrettyButton from "../../../../src-ts/components/PrettyButton"
import {interopBanner as __genes_import_interopBanner} from "../../../../src-ts/interop/haxeInterop"
import {TodoText} from "../../shared/TodoText"
import {useWorkspace} from "../WorkspaceContext"
import {TodoFilter} from "../TodoFilter"
import {Client} from "../Client"
import {StringTools} from "../../../StringTools"
import {StatusBanner} from "../components/StatusBanner"
import {TodoItemRow} from "../components/TodoItemRow"
import {ProgressGauge} from "../components/ProgressGauge"
import {ChoiceGroup} from "../components/ChoiceGroup"
import {Register} from "../../../genes/Register"
import type {Todo} from "../../shared/Todo"
import type {ChoiceGroupProps} from "../components/ChoiceGroup"
import type {ReactComponent1, ReactChild} from "../ReactTypes"
import type {WorkspaceContextValue} from "../WorkspaceContext"
import type {UseStateResult} from "../../../genes/react/UseStateResult"

export type FilterChoice = {
	count: number,
	key: string,
	label: string,
	value: TodoFilter
}

export type TodoSummary = {
	completed: number,
	open: number,
	total: number
}

function Component(): JSX.Element {
	const _keepTodoText: string = TodoText.interopBanner();
	const workspace: WorkspaceContextValue = useWorkspace();
	const titleInputRef = useRef<HTMLInputElement | null>(null);
	const todosState = useState<Todo[]>([]);
	const todos: Todo[] = todosState[0];
	const loadingState: UseStateResult<boolean> = useState<boolean>(true);
	const loading: boolean = loadingState[0];
	const reloadTokenState: UseStateResult<number> = useState<number>(0);
	const reloadToken: number = reloadTokenState[0];
	const titleState: UseStateResult<string> = useState<string>("");
	const title: string = titleState[0];
	const searchState: UseStateResult<string> = useState<string>("");
	const search: string = searchState[0];
	const submittingState: UseStateResult<boolean> = useState<boolean>(false);
	const submitting: boolean = submittingState[0];
	const busyIdsState = useState<string[]>([]);
	const busyIds: string[] = busyIdsState[0];
	const filterState: UseStateResult<TodoFilter> = useState<TodoFilter>(function () {
		return TodoFilter.All;
	});
	const filter: TodoFilter = filterState[0];
	const errorState: UseStateResult<string> = useState<string>("");
	const error: string = errorState[0];
	const loadFailedState: UseStateResult<boolean> = useState<boolean>(false);
	const loadFailed: boolean = loadFailedState[0];
	const errorCanRetryState: UseStateResult<boolean> = useState<boolean>(false);
	const errorCanRetry: boolean = errorCanRetryState[0];
	useEffect(function () {
		let cancelled: boolean = false;
		loadingState[1](true);
		Client.listTodos().then(function (next: Todo[]) {
			if (cancelled) {
				return;
			};
			todosState[1](next);
			loadFailedState[1](false);
			errorState[1]("");
			errorCanRetryState[1](false);
			loadingState[1](false);
		})["catch"](function (_) {
			if (cancelled) {
				return;
			};
			loadFailedState[1](true);
			errorState[1]("Failed to load todos");
			errorCanRetryState[1](true);
			loadingState[1](false);
		});
		return function () {
			cancelled = true;
		};
	}, [reloadToken]);
	useEffect(function () {
		const onWindowKeyDown: ((event: KeyboardEvent) => void) = function (event: KeyboardEvent) {
			if (event.key != "/") {
				return;
			};
			const active: Element | null = window.document.activeElement;
			if (active != null && (active.tagName == "INPUT" || active.tagName == "TEXTAREA")) {
				return;
			};
			event.preventDefault();
			const input: HTMLInputElement | null = titleInputRef.current;
			if (input != null) {
				input.focus();
			};
		};
		window.addEventListener("keydown", onWindowKeyDown);
		return function () {
			window.removeEventListener("keydown", onWindowKeyDown);
		};
	}, [titleInputRef]);
	const handleRetry: (() => void) = useCallback(function () {
		errorState[1]("");
		errorCanRetryState[1](false);
		reloadTokenState[1](function (previous: number) {
			return previous + 1;
		});
	}, []);
	const handleDismissError: (() => void) = useCallback(function () {
		errorState[1]("");
		errorCanRetryState[1](false);
	}, []);
	const handleToggle: ((arg0: Todo) => void) = useCallback(function (todo: Todo) {
		const targetId: string = todo.id;
		busyIdsState[1](function (current: string[]) {
			if (current.indexOf(targetId) == -1) {
				return current.concat([targetId]);
			} else {
				return current;
			};
		});
		errorState[1]("");
		errorCanRetryState[1](false);
		Client.updateTodoCompleted(todo.id, !todo.completed).then(function (updated: Todo) {
			todosState[1](function (current: Todo[]) {
				const _g: Todo[] = [];
				let _g1: number = 0;
				while (_g1 < current.length) {
					const item: Todo = current[_g1]!;
					++_g1;
					_g.push((item.id == updated.id) ? updated : item);
				};
				return _g;
			});
			workspace.announce((updated.completed) ? "Completed \"" + updated.title + "\"" : "Reopened \"" + updated.title + "\"");
			busyIdsState[1](function (current: string[]) {
				const _g_1: string[] = [];
				let _g1_1: number = 0;
				while (_g1_1 < current.length) {
					const item: string = current[_g1_1]!;
					++_g1_1;
					if (item != targetId) {
						_g_1.push(item);
					};
				};
				return _g_1;
			});
		})["catch"](function (_) {
			errorState[1]("Failed to update todo");
			errorCanRetryState[1](false);
			busyIdsState[1](function (current: string[]) {
				const _g_2: string[] = [];
				let _g1_2: number = 0;
				while (_g1_2 < current.length) {
					const item: string = current[_g1_2]!;
					++_g1_2;
					if (item != targetId) {
						_g_2.push(item);
					};
				};
				return _g_2;
			});
		});
	}, [workspace]);
	const handleDelete: ((arg0: string) => void) = useCallback(function (id: string) {
		const targetId: string = id;
		busyIdsState[1](function (current: string[]) {
			if (current.indexOf(targetId) == -1) {
				return current.concat([targetId]);
			} else {
				return current;
			};
		});
		errorState[1]("");
		errorCanRetryState[1](false);
		Client.deleteTodo(id).then(function (_: boolean) {
			todosState[1](function (current: Todo[]) {
				const _g_3: Todo[] = [];
				let _g1_3: number = 0;
				while (_g1_3 < current.length) {
					const item: Todo = current[_g1_3]!;
					++_g1_3;
					if (item.id != id) {
						_g_3.push(item);
					};
				};
				return _g_3;
			});
			workspace.announce("Removed task from ledger");
			busyIdsState[1](function (current: string[]) {
				const _g_4: string[] = [];
				let _g1_4: number = 0;
				while (_g1_4 < current.length) {
					const item: string = current[_g1_4]!;
					++_g1_4;
					if (item != targetId) {
						_g_4.push(item);
					};
				};
				return _g_4;
			});
		})["catch"](function (_) {
			errorState[1]("Failed to delete todo");
			errorCanRetryState[1](false);
			busyIdsState[1](function (current: string[]) {
				const _g_5: string[] = [];
				let _g1_5: number = 0;
				while (_g1_5 < current.length) {
					const item: string = current[_g1_5]!;
					++_g1_5;
					if (item != targetId) {
						_g_5.push(item);
					};
				};
				return _g_5;
			});
		});
	}, [workspace]);
	const items: Todo[] = todos;
	const summary: TodoSummary = useMemo(function () {
		let completedCount: number = 0;
		let _g_6: number = 0;
		while (_g_6 < items.length) {
			const todo: Todo = items[_g_6]!;
			++_g_6;
			if (todo.completed) {
				++completedCount;
			};
		};
		return {"total": items.length, "open": items.length - completedCount, "completed": completedCount};
	}, [items]);
	const counts: TodoSummary = summary;
	const filterChoices: FilterChoice[] = useMemo(function () {
		return [{"key": "all", "label": "All todos", "count": counts.total, "value": TodoFilter.All}, {"key": "open", "label": "Open todos", "count": counts.open, "value": TodoFilter.Open}, {"key": "completed", "label": "Completed todos", "count": counts.completed, "value": TodoFilter.Completed}];
	}, [counts]);
	const items1: Todo[] = todos;
	const activeFilter: TodoFilter = filter;
	const query: string = search;
	const visibleTodos: Todo[] = useMemo(function () {
		const needle: string = StringTools.trim(query).toLowerCase();
		const _g_7: Todo[] = [];
		let _g1_6: number = 0;
		while (_g1_6 < items1.length) {
			const todo: Todo = items1[_g1_6]!;
			++_g1_6;
			let matchesFilter: boolean;
			switch (activeFilter._hx_index) {
				case 0: {
					matchesFilter = true;
					break;
				}
				case 1: {
					matchesFilter = !todo.completed;
					break;
				}
				case 2: {
					matchesFilter = todo.completed;
					break;
				}
			};
			const matchesQuery: boolean = needle.length == 0 || todo.title.toLowerCase().indexOf(needle) != -1;
			if (matchesFilter && matchesQuery) {
				_g_7.push(todo);
			};
		};
		return _g_7;
	}, [items1, activeFilter, query]);
	const onAdd: (() => void) = function () {
		if (submitting) {
			return;
		};
		const trimmed: string = StringTools.trim(title);
		if (trimmed.length == 0) {
			errorState[1]("Title is required");
			errorCanRetryState[1](false);
			const input: HTMLInputElement | null = titleInputRef.current;
			if (input != null) {
				input.focus();
			};
			return;
		};
		errorState[1]("");
		errorCanRetryState[1](false);
		submittingState[1](true);
		Client.createTodo(trimmed).then(function (todo: Todo) {
			todosState[1](function (current: Todo[]) {
				return current.concat([todo]);
			});
			titleState[1]("");
			submittingState[1](false);
			workspace.announce("Added \"" + todo.title + "\"");
			const input: HTMLInputElement | null = titleInputRef.current;
			if (input != null) {
				input.focus();
			};
		})["catch"](function (_) {
			errorState[1]("Failed to create todo");
			errorCanRetryState[1](false);
			submittingState[1](false);
		});
	};
	const composerInputAttrs: {
		autoComplete: string,
		id: string,
		name: string,
		placeholder: string
	} = {"id": "new-todo-input", "name": "title", "autoComplete": "off", "placeholder": "New todo"};
	const errorView: ReactChild = (error != "") ? (errorCanRetry) ? React__genes_jsx.createElement(StatusBanner, ({message: error, tone: "error", onRetry: handleRetry, onDismiss: handleDismissError} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof StatusBanner> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))) : React__genes_jsx.createElement(StatusBanner, ({message: error, tone: "error", onDismiss: handleDismissError} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof StatusBanner> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))) : Register.unsafeCast<ReactChild>(null);
	let noticeView: ReactChild;
	const _g_8: string | null = workspace.notice;
	if (_g_8 == null) {
		noticeView = Register.unsafeCast<ReactChild>(null);
	} else {
		const text: string = _g_8;
		if (error == "") {
			const noticeText: string = text;
			noticeView = React__genes_jsx.createElement(StatusBanner, ({message: noticeText, tone: "success", onDismiss: workspace.dismissNotice} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof StatusBanner> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		} else {
			noticeView = Register.unsafeCast<ReactChild>(null);
		};
	};
	const hasActiveFilters: boolean = filter != TodoFilter.All || StringTools.trim(search).length > 0;
	let listBody: JSX.Element;
	if (loading) {
		const listBody1: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-state-title"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Loading ledger...");
		const listBody2: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-state-copy"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Reading persisted tasks from the local Express store. ");
		listBody = React__genes_jsx.createElement("div", ({className: "ledger-state-panel", "aria-busy": true, role: "status"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), listBody1, listBody2);
	} else if (loadFailed && todos.length == 0) {
		const listBody1_1: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-state-title"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Unable to load ledger");
		const listBody2_1: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-state-copy"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " The local Express API did not return your tasks. Retry once the server is reachable. ");
		const listBody3: JSX.Element = React__genes_jsx.createElement("button", ({type: "button", className: "secondary-btn", onClick: handleRetry} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Reload ledger ");
		const listBody4: JSX.Element = React__genes_jsx.createElement("div", ({className: "ledger-state-actions"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), listBody3);
		listBody = React__genes_jsx.createElement("div", ({className: "ledger-state-panel", role: "alert"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), listBody1_1, listBody2_1, listBody4);
	} else if (visibleTodos.length == 0 && !hasActiveFilters) {
		const listBody1_2: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-state-title"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Your ledger is clear");
		const listBody2_2: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-state-copy"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Add your first task above or press / at any time to focus the entry line. ");
		listBody = React__genes_jsx.createElement("div", ({className: "ledger-state-panel"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), listBody1_2, listBody2_2);
	} else if (visibleTodos.length == 0) {
		const listBody1_3: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-state-title"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "No matching tasks");
		const listBody2_3: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-state-copy"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Adjust the active filter or clear the search query to see every persisted entry. ");
		const listBody3_1: JSX.Element = React__genes_jsx.createElement("button", ({type: "button", className: "secondary-btn", onClick: function () {
			filterState[1](TodoFilter.All);
			searchState[1]("");
		}} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Reset filters ");
		const listBody4_1: JSX.Element = React__genes_jsx.createElement("div", ({className: "ledger-state-actions"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), listBody3_1);
		listBody = React__genes_jsx.createElement("div", ({className: "ledger-state-panel"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), listBody1_3, listBody2_3, listBody4_1);
	} else {
		const _g_9: JSX.Element[] = [];
		let _g1_7: number = 0;
		while (_g1_7 < visibleTodos.length) {
			const todo: Todo = visibleTodos[_g1_7]!;
			++_g1_7;
			_g_9.push(React__genes_jsx.createElement(TodoItemRow, ({key: todo.id, todo: todo, busy: busyIds.indexOf(todo.id) != -1, onToggle: handleToggle, onDelete: handleDelete} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof TodoItemRow> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		};
		listBody = React__genes_jsx.createElement("ul", ({className: "todo-list", "aria-label": "Task entries"} satisfies (React__genes_jsx.ComponentPropsWithRef<"ul"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), _g_9);
	};
	const footerMeta: JSX.Element = React__genes_jsx.createElement("span", null, "One Haxe UI compiled to TSX, createElement TS, and classic ESM");
	const footerMeta1: string = TodoListPage.interopBanner();
	const footerMeta2: JSX.Element = React__genes_jsx.createElement(React__genes_jsx.Fragment, null, footerMeta, React__genes_jsx.createElement("code", ({className: "ledger-footer-code"} satisfies (React__genes_jsx.ComponentPropsWithRef<"code"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), footerMeta1));
	const tmp: JSX.Element = React__genes_jsx.createElement("h2", ({id: "ledger-heading", className: "ledger-section-heading"} satisfies (React__genes_jsx.ComponentPropsWithRef<"h2"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Active Ledger ");
	const tmp1: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-subtitle"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), (summary.open == 0) ? "All recorded tasks are checked off." : "" + summary.open + " open item(s) waiting for review.");
	const tmp2: JSX.Element = React__genes_jsx.createElement("div", null, tmp, tmp1);
	const tmp3: JSX.Element = React__genes_jsx.createElement(ProgressGauge, ({completed: summary.completed, total: summary.total} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof ProgressGauge> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp4: JSX.Element = React__genes_jsx.createElement("section", ({className: "ledger-overview", "aria-labelledby": "ledger-heading"} satisfies (React__genes_jsx.ComponentPropsWithRef<"section"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp2, tmp3);
	const tmp5: JSX.Element = React__genes_jsx.createElement("label", ({htmlFor: "new-todo-input", className: "composer-label"} satisfies (React__genes_jsx.ComponentPropsWithRef<"label"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " New task ");
	const tmp6: JSX.Element = React__genes_jsx.createElement("kbd", ({className: "ledger-kbd"} satisfies (React__genes_jsx.ComponentPropsWithRef<"kbd"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "/");
	const tmp7: JSX.Element = React__genes_jsx.createElement("kbd", ({className: "ledger-kbd"} satisfies (React__genes_jsx.ComponentPropsWithRef<"kbd"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Enter");
	const tmp8: JSX.Element = React__genes_jsx.createElement("span", ({className: "composer-hint"} satisfies (React__genes_jsx.ComponentPropsWithRef<"span"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Press ", tmp6, " to focus, ", tmp7, " to save ");
	const tmp9: JSX.Element = React__genes_jsx.createElement("div", ({className: "composer-label-row"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp5, tmp8);
	const tmp10: JSX.Element = React__genes_jsx.createElement("input", ({...composerInputAttrs, ref: titleInputRef, className: "ledger-input", value: title, disabled: submitting, onChange: function (event: import('react').ChangeEvent<HTMLInputElement>) {
		titleState[1](event.target.value);
	}, onKeyDown: function (event: import('react').KeyboardEvent<HTMLInputElement>) {
		if (event.key == "Escape") {
			titleState[1]("");
			errorState[1]("");
			errorCanRetryState[1](false);
		};
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<"input"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp11: JSX.Element = React__genes_jsx.createElement(TodoListPage.PrettyButton, ({label: (submitting) ? "Adding..." : "Add", buttonType: "submit", disabled: submitting, variant: "primary"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof TodoListPage.PrettyButton> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp12: JSX.Element = React__genes_jsx.createElement("div", ({className: "composer-row"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp10, tmp11);
	const tmp13: JSX.Element = React__genes_jsx.createElement("form", ({className: "composer-form", onSubmit: function (event: import('react').SyntheticEvent<HTMLElement>) {
		event.preventDefault();
		onAdd();
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<"form"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp9, tmp12);
	const tmp14: JSX.Element = React__genes_jsx.createElement<ChoiceGroupProps<FilterChoice>>(ChoiceGroup.View, ({ariaLabel: "Filter tasks", items: filterChoices, isSelected: function (choice: FilterChoice) {
		return filter == choice.value;
	}, getKey: function (choice: FilterChoice) {
		return choice.key;
	}, getLabel: function (choice: FilterChoice) {
		return choice.label;
	}, getCount: function (choice: FilterChoice) {
		return choice.count;
	}, onSelect: function (choice: FilterChoice) {
		filterState[1](choice.value);
	}} satisfies (ChoiceGroupProps<FilterChoice> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp15: JSX.Element = React__genes_jsx.createElement("input", ({type: "search", className: "search-input", "aria-label": "Filter tasks by title", placeholder: "Search titles...", value: search, onChange: function (event: import('react').ChangeEvent<HTMLInputElement>) {
		searchState[1](event.target.value);
	}, onKeyDown: function (event: import('react').KeyboardEvent<HTMLInputElement>) {
		if (event.key == "Escape") {
			searchState[1]("");
		};
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<"input"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp16: JSX.Element = React__genes_jsx.createElement("div", ({className: "search-box"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp15);
	const tmp17: JSX.Element = React__genes_jsx.createElement("div", ({className: "ledger-toolbar"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp14, tmp16);
	const tmp18: JSX.Element = React__genes_jsx.createElement("section", ({className: "ledger-sheet", "aria-label": "Task workspace"} satisfies (React__genes_jsx.ComponentPropsWithRef<"section"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp13, tmp17, listBody);
	const tmp19: JSX.Element = React__genes_jsx.createElement("footer", ({className: "ledger-footer"} satisfies (React__genes_jsx.ComponentPropsWithRef<"footer"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), footerMeta2);
	return React__genes_jsx.createElement("div", ({className: "ledger-main"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp4, errorView, noticeView, tmp18, tmp19);
}
export class TodoListPage {
	declare static PrettyButton: ReactComponent1<PrettyButtonProps>;
	declare static interopBanner: (() => string);
	static Component(): JSX.Element;
	static Component(): never {
		throw this;
	}
	static get __name__(): string {
		return "todo.web.pages.TodoListPage"
	}
	get __class__(): Function {
		return TodoListPage
	}
}
TodoListPage.Component = Component;
Register.setHxClass("todo.web.pages.TodoListPage", TodoListPage);


TodoListPage.PrettyButton = __genes_import_PrettyButton
TodoListPage.interopBanner = __genes_import_interopBanner
export type PrettyButtonProps = {
	buttonType?: 'button' | 'submit' | null,
	disabled?: boolean | null,
	label: string,
	onClick?: ((() => void)) | null,
	variant?: 'primary' | 'danger' | null
}

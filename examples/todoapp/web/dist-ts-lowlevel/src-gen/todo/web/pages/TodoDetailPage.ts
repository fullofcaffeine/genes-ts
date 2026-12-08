import type {JSX} from "react"
import * as React__genes_jsx from "react"
import {useRef, useState, useEffect} from "react"
import __genes_import_PrettyButton from "../../../../src-ts/components/PrettyButton"
import {useNavigate, Link} from "react-router"
import {Router} from "../Router"
import {useWorkspace} from "../WorkspaceContext"
import {ReactRouter_Fields_} from "../../extern/ReactRouter"
import {Client} from "../Client"
import {StringTools} from "../../../StringTools"
import {StatusBanner} from "../components/StatusBanner"
import {LedgerBadge} from "../components/LedgerBadge"
import {Register} from "../../../genes/Register"
import type {Todo} from "../../shared/Todo"
import type {ReactComponent1, ReactChild} from "../ReactTypes"
import type {PrettyButtonProps} from "./TodoListPage"
import type {WorkspaceContextValue} from "../WorkspaceContext"

function Component(): JSX.Element {
	const idStr: string | null = Router.useParam("id");
	const id: string | null = idStr;
	const workspace: WorkspaceContextValue = useWorkspace();
	const titleInputRef = useRef<HTMLInputElement | null>(null);
	const [todoState, setTodoState] = useState<Todo | null>(null);
	const todo: Todo | null = todoState;
	const [titleState, setTitleState] = useState<string>("");
	const title: string = titleState;
	const [savingState, setSavingState] = useState<boolean>(false);
	const saving: boolean = savingState;
	const [errorState, setErrorState] = useState<string>("");
	const error: string = errorState;
	const navigate: ((arg0: string) => void) = useNavigate();
	useEffect(function () {
		let cancelled: boolean = false;
		if (id == null) {
			setErrorState("Missing id");
			return function () {
				cancelled = true;
			};
		};
		setErrorState("");
		Client.getTodo(id).then(function (t: Todo) {
			if (cancelled) {
				return;
			};
			setTodoState(t);
			setTitleState(t.title);
		})["catch"](function (_) {
			if (cancelled) {
				return;
			};
			setErrorState("Todo not found");
		});
		return function () {
			cancelled = true;
		};
	}, [idStr]);
	const onSave: (() => void) = function () {
		if (id == null || saving) {
			return;
		};
		const trimmed: string = StringTools.trim(title);
		if (trimmed.length == 0) {
			setErrorState("Title is required");
			const input: HTMLInputElement | null = titleInputRef.current;
			if (input != null) {
				input.focus();
			};
			return;
		};
		setErrorState("");
		setSavingState(true);
		Client.updateTodoTitle(id, trimmed).then(function (updated: Todo) {
			setTodoState(updated);
			setSavingState(false);
			workspace.announce("Saved \"" + updated.title + "\"");
			navigate("/");
		})["catch"](function (_) {
			setErrorState("Failed to save");
			setSavingState(false);
		});
	};
	const onToggleStatus: ((current: Todo) => void) = function (current: Todo) {
		if (saving) {
			return;
		};
		setSavingState(true);
		setErrorState("");
		Client.updateTodoCompleted(current.id, !current.completed).then(function (updated: Todo) {
			setTodoState(updated);
			setSavingState(false);
			workspace.announce((updated.completed) ? "Completed \"" + updated.title + "\"" : "Reopened \"" + updated.title + "\"");
		})["catch"](function (_) {
			setErrorState("Failed to update status");
			setSavingState(false);
		});
	};
	const onDelete: ((targetId: string) => void) = function (targetId: string) {
		if (saving) {
			return;
		};
		setSavingState(true);
		setErrorState("");
		Client.deleteTodo(targetId).then(function (_: boolean) {
			setSavingState(false);
			workspace.announce("Removed task from ledger");
			navigate("/");
		})["catch"](function (_) {
			setErrorState("Failed to delete");
			setSavingState(false);
		});
	};
	if (todo == null && error != "") {
		const tmp: JSX.Element = React__genes_jsx.createElement(StatusBanner, ({message: error, tone: "error"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof StatusBanner> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const tmp1: JSX.Element = React__genes_jsx.createElement(Link, ({to: "/", className: "detail-back-link", children: "Back"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Link> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const tmp2: JSX.Element = React__genes_jsx.createElement("div", null, tmp1);
		return React__genes_jsx.createElement("section", ({className: "ledger-sheet", "aria-label": "Task unavailable"} satisfies (React__genes_jsx.ComponentPropsWithRef<"section"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp, tmp2);
	};
	if (todo == null) {
		const tmp_1: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-state-title"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Loading task...");
		const tmp1_1: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-state-copy"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Fetching the persisted record for this route. ");
		return React__genes_jsx.createElement("section", ({className: "ledger-sheet", "aria-busy": true, role: "status"} satisfies (React__genes_jsx.ComponentPropsWithRef<"section"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp_1, tmp1_1);
	};
	const todoValue: Todo = todo;
	const inlineError: ReactChild = (error != "") ? React__genes_jsx.createElement(StatusBanner, ({message: error, tone: "error", onDismiss: function () {
		setErrorState("");
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof StatusBanner> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))) : Register.unsafeCast<ReactChild>(null);
	const tmp_2: JSX.Element = React__genes_jsx.createElement(Link, ({to: "/", className: "detail-back-link", children: "← Back"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Link> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp1_2: JSX.Element = React__genes_jsx.createElement(LedgerBadge, ({label: (todoValue.completed) ? "Done" : "Open", tone: (todoValue.completed) ? "completed" : "open"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof LedgerBadge> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp2_1: JSX.Element = React__genes_jsx.createElement("div", ({className: "detail-header"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp_2, tmp1_2);
	const tmp3: JSX.Element = React__genes_jsx.createElement("h2", ({id: "detail-heading", className: "ledger-section-heading"} satisfies (React__genes_jsx.ComponentPropsWithRef<"h2"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Task Details ");
	const tmp4: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-subtitle"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Edit the persisted title, flip completion state, or archive this entry. ");
	const tmp5: JSX.Element = React__genes_jsx.createElement("div", null, tmp3, tmp4);
	const tmp6: JSX.Element = React__genes_jsx.createElement("span", ({className: "detail-meta-label"} satisfies (React__genes_jsx.ComponentPropsWithRef<"span"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Record ID");
	const tmp7: JSX.Element = React__genes_jsx.createElement("code", ({className: "detail-meta-value", "data-screenshot-dynamic": "true"} satisfies (React__genes_jsx.ComponentPropsWithRef<"code"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), todoValue.id);
	const tmp8: JSX.Element = React__genes_jsx.createElement("div", ({className: "detail-meta-cell"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp6, tmp7);
	const tmp9: JSX.Element = React__genes_jsx.createElement("span", ({className: "detail-meta-label"} satisfies (React__genes_jsx.ComponentPropsWithRef<"span"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Created");
	const tmp10: JSX.Element = React__genes_jsx.createElement("code", ({className: "detail-meta-value", "data-screenshot-dynamic": "true"} satisfies (React__genes_jsx.ComponentPropsWithRef<"code"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), todoValue.createdAt);
	const tmp11: JSX.Element = React__genes_jsx.createElement("div", ({className: "detail-meta-cell"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp9, tmp10);
	const tmp12: JSX.Element = React__genes_jsx.createElement("span", ({className: "detail-meta-label"} satisfies (React__genes_jsx.ComponentPropsWithRef<"span"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Updated");
	const tmp13: JSX.Element = React__genes_jsx.createElement("code", ({className: "detail-meta-value", "data-screenshot-dynamic": "true"} satisfies (React__genes_jsx.ComponentPropsWithRef<"code"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), todoValue.updatedAt);
	const tmp14: JSX.Element = React__genes_jsx.createElement("div", ({className: "detail-meta-cell"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp12, tmp13);
	const tmp15: JSX.Element = React__genes_jsx.createElement("div", ({className: "detail-meta-grid"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp8, tmp11, tmp14);
	const tmp16: JSX.Element = React__genes_jsx.createElement("span", null, "Title");
	const tmp17: JSX.Element = React__genes_jsx.createElement("input", ({id: "detail-title-input", ref: titleInputRef, className: "ledger-input", value: title, disabled: saving, onChange: function (event: import('react').ChangeEvent<HTMLInputElement>) {
		setTitleState(event.target.value);
	}, onKeyDown: function (event: import('react').KeyboardEvent<HTMLInputElement>) {
		if (event.key == "Escape") {
			setTitleState(todoValue.title);
		};
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<"input"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp18: JSX.Element = React__genes_jsx.createElement("label", ({htmlFor: "detail-title-input", className: "detail-field"} satisfies (React__genes_jsx.ComponentPropsWithRef<"label"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp16, tmp17);
	const tmp19: JSX.Element = React__genes_jsx.createElement(TodoDetailPage.PrettyButton, ({label: (saving) ? "Saving..." : "Save", buttonType: "submit", disabled: saving, variant: "primary"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof TodoDetailPage.PrettyButton> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp20: JSX.Element = React__genes_jsx.createElement("button", ({type: "button", className: "secondary-btn", disabled: saving, onClick: function () {
		onToggleStatus(todoValue);
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), (todoValue.completed) ? "Mark open" : "Mark completed");
	const tmp21: JSX.Element = React__genes_jsx.createElement("div", ({className: "detail-actions-primary"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp19, tmp20);
	const tmp22: JSX.Element = React__genes_jsx.createElement(TodoDetailPage.PrettyButton, ({label: "Delete", onClick: function () {
		onDelete(todoValue.id);
	}, disabled: saving, variant: "danger"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof TodoDetailPage.PrettyButton> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp23: JSX.Element = React__genes_jsx.createElement("div", ({className: "detail-actions"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp21, tmp22);
	const tmp24: JSX.Element = React__genes_jsx.createElement("form", ({className: "detail-form", onSubmit: function (event: import('react').SyntheticEvent<HTMLElement>) {
		event.preventDefault();
		onSave();
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<"form"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp18, tmp23);
	return React__genes_jsx.createElement("section", ({className: "ledger-sheet", "aria-labelledby": "detail-heading"} satisfies (React__genes_jsx.ComponentPropsWithRef<"section"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp2_1, tmp5, inlineError, tmp15, tmp24);
}
export class TodoDetailPage {
	declare static PrettyButton: ReactComponent1<PrettyButtonProps>;
	static Component(): JSX.Element;
	static Component(): never {
		throw this;
	}
	static get __name__(): string {
		return "todo.web.pages.TodoDetailPage"
	}
	get __class__(): Function {
		return TodoDetailPage
	}
}
TodoDetailPage.Component = Component;
Register.setHxClass("todo.web.pages.TodoDetailPage", TodoDetailPage);


TodoDetailPage.PrettyButton = __genes_import_PrettyButton

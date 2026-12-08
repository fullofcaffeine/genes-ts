import type {JSX} from "react"
import __genes_import_PrettyButton from "../../../../src-ts/components/PrettyButton"
import {useRef, useState, useEffect} from "react"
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
		const tmp: JSX.Element = <StatusBanner message={error} tone="error" />;
		const tmp1: JSX.Element = <Link to="/" className="detail-back-link">Back</Link>;
		return <section className="ledger-sheet" aria-label="Task unavailable">{tmp}<div>{tmp1}</div></section>;
	};
	if (todo == null) {
		return <section className="ledger-sheet" aria-busy role="status"><p className="ledger-state-title">Loading task...</p><p className="ledger-state-copy"> Fetching the persisted record for this route. </p></section>;
	};
	const todoValue: Todo = todo;
	const inlineError: ReactChild = (error != "") ? <StatusBanner message={error} tone="error" onDismiss={function () {
		setErrorState("");
	}} /> : Register.unsafeCast<ReactChild>(null);
	const tmp_1: JSX.Element = <Link to="/" className="detail-back-link">← Back</Link>;
	const tmp1_1: JSX.Element = <LedgerBadge label={(todoValue.completed) ? "Done" : "Open"} tone={(todoValue.completed) ? "completed" : "open"} />;
	const div: JSX.Element = <div className="detail-header">{tmp_1}{tmp1_1}</div>;
	const div_1: JSX.Element = <div><h2 id="detail-heading" className="ledger-section-heading"> Task Details </h2><p className="ledger-subtitle"> Edit the persisted title, flip completion state, or archive this entry. </p></div>;
	const span: JSX.Element = <span className="detail-meta-label">Record ID</span>;
	const code: JSX.Element = <code className="detail-meta-value" data-screenshot-dynamic="true">{todoValue.id}</code>;
	const div_2: JSX.Element = <div className="detail-meta-cell">{span}{code}</div>;
	const span_1: JSX.Element = <span className="detail-meta-label">Created</span>;
	const code_1: JSX.Element = <code className="detail-meta-value" data-screenshot-dynamic="true">{todoValue.createdAt}</code>;
	const div_3: JSX.Element = <div className="detail-meta-cell">{span_1}{code_1}</div>;
	const span_2: JSX.Element = <span className="detail-meta-label">Updated</span>;
	const code_2: JSX.Element = <code className="detail-meta-value" data-screenshot-dynamic="true">{todoValue.updatedAt}</code>;
	const div_4: JSX.Element = <div className="detail-meta-grid">{div_2}{div_3}<div className="detail-meta-cell">{span_2}{code_2}</div></div>;
	const label: JSX.Element = <label htmlFor="detail-title-input" className="detail-field"><span>Title</span><input id="detail-title-input" ref={titleInputRef} className="ledger-input" value={title} disabled={saving} onChange={function (event: import('react').ChangeEvent<HTMLInputElement>) {
		setTitleState(event.target.value);
	}} onKeyDown={function (event: import('react').KeyboardEvent<HTMLInputElement>) {
		if (event.key == "Escape") {
			setTitleState(todoValue.title);
		};
	}} /></label>;
	const tmp19: JSX.Element = <TodoDetailPage.PrettyButton label={(saving) ? "Saving..." : "Save"} buttonType="submit" disabled={saving} variant="primary" />;
	const button: JSX.Element = <button type="button" className="secondary-btn" disabled={saving} onClick={function () {
		onToggleStatus(todoValue);
	}}>{(todoValue.completed) ? "Mark open" : "Mark completed"}</button>;
	const div_5: JSX.Element = <div className="detail-actions-primary">{tmp19}{button}</div>;
	const tmp22: JSX.Element = <TodoDetailPage.PrettyButton label="Delete" onClick={function () {
		onDelete(todoValue.id);
	}} disabled={saving} variant="danger" />;
	return <section className="ledger-sheet" aria-labelledby="detail-heading">{div}{div_1}{inlineError}{div_4}<form className="detail-form" onSubmit={function (event: import('react').SyntheticEvent<HTMLElement>) {
		event.preventDefault();
		onSave();
	}}>{label}<div className="detail-actions">{div_5}{tmp22}</div></form></section>;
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
//# sourceMappingURL=TodoDetailPage.tsx.map

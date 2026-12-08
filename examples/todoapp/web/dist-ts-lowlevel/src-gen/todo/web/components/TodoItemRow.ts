import type {JSX} from "react"
import * as React__genes_jsx from "react"
import {Link} from "react-router"
import {LedgerBadge} from "./LedgerBadge"
import {Register} from "../../../genes/Register"
import type {Todo} from "../../shared/Todo"
import type {LedgerBadgeProps} from "./LedgerBadge"
import type {ReactChild} from "../ReactTypes"

export type TodoItemRowProps = {
	busy: boolean,
	onDelete: (arg0: string) => void,
	onToggle: (arg0: Todo) => void,
	todo: Todo
}

export function TodoItemRow(props: TodoItemRowProps): JSX.Element {
	const todo: Todo = props.todo;
	const badgeProps: LedgerBadgeProps = {"label": (todo.completed) ? "Done" : "Open", "tone": ((todo.completed) ? "completed" : "open" as 'neutral' | 'open' | 'completed' | 'danger' | null)};
	const titleView: ReactChild = (todo.completed) ? React__genes_jsx.createElement("s", null, todo.title) : todo.title;
	return React__genes_jsx.createElement("li", ({className: "todo-row", "data-completed": todo.completed, "data-busy": props.busy} satisfies (React__genes_jsx.ComponentPropsWithRef<"li"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), React__genes_jsx.createElement("input", ({type: "checkbox", className: "todo-checkbox", checked: todo.completed, disabled: props.busy, "aria-label": "Mark \"" + todo.title + "\" as " + ((todo.completed) ? "open" : "completed"), onChange: function () {
		props.onToggle(todo);
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<"input"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))), React__genes_jsx.createElement(Link, ({to: "/todos/" + todo.id, className: "todo-link", children: titleView} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Link> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))), React__genes_jsx.createElement(LedgerBadge, ({...badgeProps} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof LedgerBadge> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))), React__genes_jsx.createElement("button", ({type: "button", className: "todo-delete-btn", disabled: props.busy, onClick: function () {
		props.onDelete(todo.id);
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Delete "));
}

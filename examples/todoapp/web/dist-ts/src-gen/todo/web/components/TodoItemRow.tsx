import type {JSX} from "react"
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
	const titleView: ReactChild = (todo.completed) ? <s>{todo.title}</s> : todo.title;
	return <li className="todo-row" data-completed={todo.completed} data-busy={props.busy}><input type="checkbox" className="todo-checkbox" checked={todo.completed} disabled={props.busy} aria-label={"Mark \"" + todo.title + "\" as " + ((todo.completed) ? "open" : "completed")} onChange={function () {
		props.onToggle(todo);
	}} /><Link to={"/todos/" + todo.id} className="todo-link">{titleView}</Link><LedgerBadge {...badgeProps} /><button type="button" className="todo-delete-btn" disabled={props.busy} onClick={function () {
		props.onDelete(todo.id);
	}}> Delete </button></li>;
}
//# sourceMappingURL=TodoItemRow.tsx.map

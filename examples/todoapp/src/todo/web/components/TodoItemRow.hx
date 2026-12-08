package todo.web.components;

import genes.react.Element;
import genes.react.JSX.*;
import todo.extern.ReactRouter.Link;
import todo.shared.Todo;
import todo.shared.TodoId;
import todo.web.ReactTypes.ReactChild;
import todo.web.components.LedgerBadge.BadgeTone;
import todo.web.components.LedgerBadge.LedgerBadge;
import todo.web.components.LedgerBadge.LedgerBadgeProps;

typedef TodoItemRowProps = {
  final todo: Todo;
  final busy: Bool;
  final onToggle: Todo->Void;
  final onDelete: TodoId->Void;
}

@:genes.reactComponent
function TodoItemRow(props: TodoItemRowProps): Element {
  final todo = props.todo;
  final badgeProps: LedgerBadgeProps = {
    label: todo.completed ? "Done" : "Open",
    tone: todo.completed ? BadgeTone.Completed : BadgeTone.Open
  };
  final titleView: ReactChild = todo.completed ? <s>{todo.title}</s> : todo.title;

  return <li
    className="todo-row"
    data-completed={todo.completed}
    data-busy={props.busy}
  >
    <input
      type="checkbox"
      className="todo-checkbox"
      checked={todo.completed}
      disabled={props.busy}
      aria-label={'Mark "${todo.title}" as ${todo.completed ? "open" : "completed"}'}
      onChange={() -> props.onToggle(todo)}
    />
    <Link to={'/todos/${todo.id}'} className="todo-link">
      {titleView}
    </Link>
    <LedgerBadge {...badgeProps} />
    <button
      type="button"
      className="todo-delete-btn"
      disabled={props.busy}
      onClick={() -> props.onDelete(todo.id)}
    >
      Delete
    </button>
  </li>;
}

package todo.web.pages;

import genes.react.Element;
import genes.react.JSX.*;
import genes.react.React.deps;
import genes.react.React.useCallback;
import genes.react.React.useEffect;
import genes.react.React.useMemo;
import genes.react.React.useRef;
import genes.react.React.useState;
import genes.react.React.useStateLazy;
import genes.react.ReactRef.RefObject;
import genes.ts.Imports;
import js.Browser;
import js.html.InputElement;
import todo.shared.Todo;
import todo.shared.TodoId;
import todo.shared.TodoText;
import todo.web.Client;
import todo.web.ReactTypes.ReactChild;
import todo.web.ReactTypes.ReactComponent1;
import todo.web.ReactTypes.ReactElement;
import todo.web.TodoFilter;
import todo.web.WorkspaceContext.useWorkspace;
import todo.web.components.ChoiceGroup;
import todo.web.components.ProgressGauge.ProgressGauge;
import todo.web.components.StatusBanner.BannerTone;
import todo.web.components.StatusBanner.StatusBanner;
import todo.web.components.TodoItemRow.TodoItemRow;

private typedef FilterChoice = {
  final key: String;
  final label: String;
  final count: Int;
  final value: TodoFilter;
}

private typedef TodoSummary = {
  final total: Int;
  final open: Int;
  final completed: Int;
}

class TodoListPage {
  /**
   * TS-authored component imported from Haxe.
   *
   * This is the “Haxe imports TS/TSX” direction of the interop story.
   */
  static final PrettyButton: ReactComponent1<PrettyButtonProps> = Imports.defaultImport("../../../../src-ts/components/PrettyButton");

  /**
   * TS-authored function that imports and calls back into a Haxe-emitted value.
   *
   * This is the “TS imports Haxe output” direction of the interop story:
   * `examples/todoapp/web/src-ts/interop/haxeInterop.ts` imports `TodoText` from
   * generated output and then re-exports a stable banner function.
   */
  static final interopBanner: Void->
    String = Imports.namedImport("../../../../src-ts/interop/haxeInterop",
    "interopBanner");

  @:genes.reactComponent
  public static function Component(): ReactElement {
    // Keep the Haxe-emitted symbol in the JS/TS output even though it's referenced
    // “indirectly” from TS-only code (Haxe DCE can't see TS imports).
    final _keepTodoText = TodoText.interopBanner();

    final workspace = useWorkspace();
    // Same macro compiler-metadata escape as `useState`; the ref stays `RefObject<InputElement>`.
    @:nullSafety(Off)
    final titleInputRef: RefObject<InputElement> = useRef((null : Null<InputElement>));

    // See TodoDetailPage: the escape is for the macro's compiler metadata,
    // not for the non-null array stored in application state.
    @:nullSafety(Off)
    final todosState = useState(([] : Array<Todo>));
    final todos = todosState.value;

    final loadingState = useState(true);
    final loading = loadingState.value;

    final reloadTokenState = useState(0);
    final reloadToken = reloadTokenState.value;

    final titleState = useState("");
    final title = titleState.value;

    final searchState = useState("");
    final search = searchState.value;

    final submittingState = useState(false);
    final submitting = submittingState.value;

    @:nullSafety(Off)
    final busyIdsState = useState(([] : Array<String>));
    final busyIds = busyIdsState.value;

    final filterState = useStateLazy(() -> TodoFilter.All);
    final filter = filterState.value;

    final errorState = useState("");
    final error = errorState.value;

    final loadFailedState = useState(false);
    final loadFailed = loadFailedState.value;

    final errorCanRetryState = useState(false);
    final errorCanRetry = errorCanRetryState.value;

    useEffect(function(): Void->Void {
      var cancelled = false;
      loadingState.set(true);
      Client.listTodos().then(next -> {
        if (cancelled)
          return;
        todosState.set(next);
        loadFailedState.set(false);
        errorState.set("");
        errorCanRetryState.set(false);
        loadingState.set(false);
      }).catchError(_ -> {
        if (cancelled)
          return;
        loadFailedState.set(true);
        errorState.set("Failed to load todos");
        errorCanRetryState.set(true);
        loadingState.set(false);
      });
      return function(): Void {
        cancelled = true;
      };
    }, deps(reloadToken));

    useEffect(function(): Void->Void {
      final onWindowKeyDown = (event: js.html.KeyboardEvent) -> {
        if (event.key != "/")
          return;
        final active: Null<js.html.DOMElement> = Browser.document.activeElement;
        if (active != null
          && (active.tagName == "INPUT" || active.tagName == "TEXTAREA"))
          return;
        event.preventDefault();
        final input = titleInputRef.current;
        if (input != null)
          input.focus();
      };
      Browser.window.addEventListener("keydown", onWindowKeyDown);
      return function(): Void {
        Browser.window.removeEventListener("keydown", onWindowKeyDown);
      };
    }, deps(titleInputRef));

    final handleRetry = useCallback(() -> {
      errorState.set("");
      errorCanRetryState.set(false);
      reloadTokenState.update(previous -> previous + 1);
    }, deps());

    final handleDismissError = useCallback(() -> {
      errorState.set("");
      errorCanRetryState.set(false);
    }, deps());

    final handleToggle = useCallback(function(todo: Todo): Void {
      final targetId: String = todo.id;
      busyIdsState.update(current ->
        current.indexOf(targetId) == -1 ? current.concat([targetId]) : current);
      errorState.set("");
      errorCanRetryState.set(false);
      Client.updateTodoCompleted(todo.id, !todo.completed).then(updated -> {
        todosState.update(current -> [
          for (item in current)
            item.id == updated.id ? updated : item
        ]);
        workspace.announce(updated.completed ? 'Completed "${updated.title}"' : 'Reopened "${updated.title}"');
        busyIdsState.update(current -> [
          for (item in current)
            if (item != targetId) item
        ]);
      }).catchError(_ -> {
        errorState.set("Failed to update todo");
        errorCanRetryState.set(false);
        busyIdsState.update(current -> [
          for (item in current)
            if (item != targetId) item
        ]);
      });
    }, deps(workspace));

    final handleDelete = useCallback(function(id: TodoId): Void {
      final targetId: String = id;
      busyIdsState.update(current ->
        current.indexOf(targetId) == -1 ? current.concat([targetId]) : current);
      errorState.set("");
      errorCanRetryState.set(false);
      Client.deleteTodo(id).then(_ -> {
        todosState.update(current ->
          [for (item in current) if (item.id != id) item]);
        workspace.announce("Removed task from ledger");
        busyIdsState.update(current -> [
          for (item in current)
            if (item != targetId) item
        ]);
      }).catchError(_ -> {
        errorState.set("Failed to delete todo");
        errorCanRetryState.set(false);
        busyIdsState.update(current -> [
          for (item in current)
            if (item != targetId) item
        ]);
      });
    }, deps(workspace));

    final summary: TodoSummary = useMemo(function(items): TodoSummary {
      var completedCount = 0;
      for (todo in items) {
        if (todo.completed)
          completedCount++;
      }
      return {
        total: items.length,
        open: items.length - completedCount,
        completed: completedCount
      };
    }, deps(todos));

    final filterChoices: Array<FilterChoice> = useMemo(function(counts): Array<FilterChoice> {
      return [
        {
          key: "all",
          label: "All todos",
          count: counts.total,
          value: TodoFilter.All
        },
        {
          key: "open",
          label: "Open todos",
          count: counts.open,
          value: TodoFilter.Open
        },
        {
          key: "completed",
          label: "Completed todos",
          count: counts.completed,
          value: TodoFilter.Completed
        }
      ];
    }, deps(summary));

    final visibleTodos: Array<Todo> = useMemo((items, activeFilter, query) -> {
      final needle = StringTools.trim(query).toLowerCase();
      return [
        for (todo in items) {
          final matchesFilter = switch activeFilter {
            case All: true;
            case Open: !todo.completed;
            case Completed: todo.completed;
          };
          final matchesQuery = needle.length == 0
            || todo.title.toLowerCase().indexOf(needle) != -1;
          if (matchesFilter && matchesQuery) todo;
        }
      ];
    }, deps(todos, filter, search));

    function onAdd() {
      if (submitting)
        return;
      final trimmed = StringTools.trim(title);
      if (trimmed.length == 0) {
        errorState.set("Title is required");
        errorCanRetryState.set(false);
        final input = titleInputRef.current;
        if (input != null)
          input.focus();
        return;
      }
      errorState.set("");
      errorCanRetryState.set(false);
      submittingState.set(true);
      Client.createTodo(trimmed).then(todo -> {
        todosState.update(current -> current.concat([todo]));
        titleState.set("");
        submittingState.set(false);
        workspace.announce('Added "${todo.title}"');
        final input = titleInputRef.current;
        if (input != null)
          input.focus();
      }).catchError(_ -> {
        errorState.set("Failed to create todo");
        errorCanRetryState.set(false);
        submittingState.set(false);
      });
    }

    final composerInputAttrs = {
      id: "new-todo-input",
      name: "title",
      autoComplete: "off",
      placeholder: "New todo"
    };

    // The Haxe formatter does not yet understand self-closing component HXX reliably.
    // @formatter:off
    final errorView: ReactChild = error != "" ? (errorCanRetry ? <StatusBanner
      message={error}
      tone={BannerTone.Error}
      onRetry={handleRetry}
      onDismiss={handleDismissError}
    /> : <StatusBanner
      message={error}
      tone={BannerTone.Error}
      onDismiss={handleDismissError}
    />) : null;

    final noticeView: ReactChild = switch workspace.notice {
      case null: null;
      case text if (error == ""):
        final noticeText: String = text;
        <StatusBanner
          message={noticeText}
          tone={BannerTone.Success}
          onDismiss={workspace.dismissNotice}
        />;
      case _: null;
    };
    // @formatter:on
    final hasActiveFilters = filter != TodoFilter.All
      || StringTools.trim(search).length > 0;

    final listBody: Element = if (loading) {
      <div className="ledger-state-panel" aria-busy={true} role="status">
        <p className="ledger-state-title">Loading ledger...</p>
        <p className="ledger-state-copy">
          Reading persisted tasks from the local Express store.
        </p>
      </div>;
    } else if (loadFailed && todos.length == 0) {
      <div className="ledger-state-panel" role="alert">
        <p className="ledger-state-title">Unable to load ledger</p>
        <p className="ledger-state-copy">
          The local Express API did not return your tasks. Retry once the server
          is reachable.
        </p>
        <div className="ledger-state-actions">
          <button
            type="button"
            className="secondary-btn"
            onClick={handleRetry}
          >
            Reload ledger
          </button>
        </div>
      </div>;
    } else if (visibleTodos.length == 0 && !hasActiveFilters) {
      <div className="ledger-state-panel">
        <p className="ledger-state-title">Your ledger is clear</p>
        <p className="ledger-state-copy">
          Add your first task above or press / at any time to focus the entry
          line.
        </p>
      </div>;
    } else if (visibleTodos.length == 0) {
      <div className="ledger-state-panel">
        <p className="ledger-state-title">No matching tasks</p>
        <p className="ledger-state-copy">
          Adjust the active filter or clear the search query to see every
          persisted entry.
        </p>
        <div className="ledger-state-actions">
          <button
            type="button"
            className="secondary-btn"
            onClick={() -> {
              filterState.set(TodoFilter.All);
              searchState.set("");
            }}
          >
            Reset filters
          </button>
        </div>
      </div>;
    } else {
      <ul className="todo-list" aria-label="Task entries">
        {[
          for (todo in visibleTodos)
            <TodoItemRow
              key={todo.id}
              todo={todo}
              busy={busyIds.indexOf(todo.id) != -1}
              onToggle={handleToggle}
              onDelete={handleDelete}
            />
        ]}
      </ul>;
    };

    final footerMeta = jsx('<>
      <span>One Haxe UI compiled to TSX, createElement TS, and classic ESM</span>
      <code className="ledger-footer-code">{interopBanner()}</code>
    </>');

    return <div className="ledger-main">
      <section className="ledger-overview" aria-labelledby="ledger-heading">
        <div>
          <h2 id="ledger-heading" className="ledger-section-heading">
            Active Ledger
          </h2>
          <p className="ledger-subtitle">
            {summary.open == 0 ? "All recorded tasks are checked off." : '${summary.open} open item(s) waiting for review.'}
          </p>
        </div>
        <ProgressGauge completed={summary.completed} total={summary.total} />
      </section>
      {errorView}
      {noticeView}
      <section className="ledger-sheet" aria-label="Task workspace">
        <form
          className="composer-form"
          onSubmit={event -> {
            event.preventDefault();
            onAdd();
          }}
        >
          <div className="composer-label-row">
            <label htmlFor="new-todo-input" className="composer-label">
              New task
            </label>
            <span className="composer-hint">
              Press <kbd className="ledger-kbd">/</kbd> to focus, <kbd className="ledger-kbd">Enter</kbd> to save
            </span>
          </div>
          <div className="composer-row">
            <input
              {...composerInputAttrs}
              ref={titleInputRef}
              className="ledger-input"
              value={title}
              disabled={submitting}
              onChange={event -> titleState.set(event.target.value)}
              onKeyDown={event -> {
                if (event.key == "Escape") {
                  titleState.set("");
                  errorState.set("");
                  errorCanRetryState.set(false);
                }
              }}
            />
            <PrettyButton
              label={submitting ? "Adding..." : "Add"}
              buttonType={PrettyButtonType.Submit}
              disabled={submitting}
              variant={PrettyButtonVariant.Primary}
            />
          </div>
        </form>
        <div className="ledger-toolbar">
          <ChoiceGroup.View
            ariaLabel="Filter tasks"
            items={filterChoices}
            isSelected={choice -> filter == choice.value}
            getKey={choice -> choice.key}
            getLabel={choice -> choice.label}
            getCount={choice -> choice.count}
            onSelect={choice -> filterState.set(choice.value)}
          />
          <div className="search-box">
            <input
              type="search"
              className="search-input"
              aria-label="Filter tasks by title"
              placeholder="Search titles..."
              value={search}
              onChange={event -> searchState.set(event.target.value)}
              onKeyDown={event -> {
                if (event.key == "Escape")
                  searchState.set("");
              }}
            />
          </div>
        </div>
        {listBody}
      </section>
      <footer className="ledger-footer">{footerMeta}</footer>
    </div>;
  }
}

typedef PrettyButtonProps = {
  final label: String;
  final ?onClick: Void->Void;
  final ?variant: PrettyButtonVariant;
  final ?buttonType: PrettyButtonType;
  final ?disabled: Bool;
}

/**
 * Narrow string union used by the TS-authored `PrettyButton` component.
 *
 * Why:
 * - In TypeScript this is a literal string union (`'primary' | 'danger'`).
 * - We want the emitted TS to preserve that exact union so TS consumers get the
 *   same per-prop UX as hand-written TSX.
 *
 * What:
 * - A Haxe `enum abstract` over `String` representing the allowed variants.
 *
 * How:
 * - `@:ts.type("'primary' | 'danger'")` pins the emitted TS type to the literal
 *   union instead of expanding to `string`.
 */
@:ts.type("'primary' | 'danger'")
enum abstract PrettyButtonVariant(String) to String {
  var Primary = "primary";
  var Danger = "danger";
}

@:ts.type("'button' | 'submit'")
enum abstract PrettyButtonType(String) to String {
  var Button = "button";
  var Submit = "submit";
}

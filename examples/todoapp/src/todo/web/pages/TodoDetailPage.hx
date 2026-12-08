package todo.web.pages;

import genes.react.JSX.*;
import genes.react.React.deps;
import genes.react.React.useEffect;
import genes.react.React.useRef;
import genes.react.React.useState;
import genes.react.ReactRef.RefObject;
import genes.ts.Imports;
import js.html.InputElement;
import todo.extern.ReactRouter.Link;
import todo.extern.ReactRouter.useNavigate;
import todo.shared.Todo;
import todo.shared.TodoId;
import todo.web.Client;
import todo.web.ReactTypes.ReactChild;
import todo.web.ReactTypes.ReactComponent1;
import todo.web.ReactTypes.ReactElement;
import todo.web.Router;
import todo.web.WorkspaceContext.useWorkspace;
import todo.web.components.LedgerBadge.BadgeTone;
import todo.web.components.LedgerBadge.LedgerBadge;
import todo.web.components.StatusBanner.BannerTone;
import todo.web.components.StatusBanner.StatusBanner;
import todo.web.pages.TodoListPage.PrettyButtonProps;
import todo.web.pages.TodoListPage.PrettyButtonType;
import todo.web.pages.TodoListPage.PrettyButtonVariant;

class TodoDetailPage {
  static final PrettyButton: ReactComponent1<PrettyButtonProps> = Imports.defaultImport("../../../../src-ts/components/PrettyButton");

  @:genes.reactComponent
  public static function Component(): ReactElement {
    final idStr = Router.useParam("id");
    final id: Null<TodoId> = idStr;
    final workspace = useWorkspace();
    // Same macro compiler-metadata escape as `useState`; the ref stays `RefObject<InputElement>`.
    @:nullSafety(Off)
    final titleInputRef: RefObject<InputElement> = useRef((null : Null<InputElement>));

    // The React macro preserves this explicit generic witness through compiler
    // metadata that Haxe's null checker cannot currently prove non-null. Keep
    // the escape on this one call; the state value remains `Null<Todo>`.
    @:nullSafety(Off)
    final todoState = useState((null : Null<Todo>));
    final todo = todoState.value;

    final titleState = useState("");
    final title = titleState.value;

    final savingState = useState(false);
    final saving = savingState.value;

    final errorState = useState("");
    final error = errorState.value;

    final navigate = useNavigate();

    useEffect(function(): Void->Void {
      var cancelled = false;
      if (id == null) {
        errorState.set("Missing id");
        return function(): Void {
          cancelled = true;
        };
      }
      errorState.set("");
      Client.getTodo(id).then(t -> {
        if (cancelled)
          return;
        todoState.set(t);
        titleState.set(t.title);
      }).catchError(_ -> {
        if (cancelled)
          return;
        errorState.set("Todo not found");
      });
      return function(): Void {
        cancelled = true;
      };
    }, deps(idStr));

    function onSave() {
      if (id == null || saving)
        return;
      final trimmed = StringTools.trim(title);
      if (trimmed.length == 0) {
        errorState.set("Title is required");
        final input = titleInputRef.current;
        if (input != null)
          input.focus();
        return;
      }
      errorState.set("");
      savingState.set(true);
      Client.updateTodoTitle(id, trimmed).then(updated -> {
        todoState.set(updated);
        savingState.set(false);
        workspace.announce('Saved "${updated.title}"');
        navigate("/");
      }).catchError(_ -> {
        errorState.set("Failed to save");
        savingState.set(false);
      });
    }

    function onToggleStatus(current: Todo) {
      if (saving)
        return;
      savingState.set(true);
      errorState.set("");
      Client.updateTodoCompleted(current.id, !current.completed)
        .then(updated -> {
          todoState.set(updated);
          savingState.set(false);
          workspace.announce(updated.completed ? 'Completed "${updated.title}"' : 'Reopened "${updated.title}"');
        })
        .catchError(_ -> {
          errorState.set("Failed to update status");
          savingState.set(false);
        });
    }

    function onDelete(targetId: TodoId) {
      if (saving)
        return;
      savingState.set(true);
      errorState.set("");
      Client.deleteTodo(targetId).then(_ -> {
        savingState.set(false);
        workspace.announce("Removed task from ledger");
        navigate("/");
      }).catchError(_ -> {
        errorState.set("Failed to delete");
        savingState.set(false);
      });
    }

    if (todo == null && error != "")
      return <section className="ledger-sheet" aria-label="Task unavailable">
        <StatusBanner message={error} tone={BannerTone.Error} />
        <div>
          <Link to="/" className="detail-back-link">Back</Link>
        </div>
      </section>;

    if (todo == null)
      return <section className="ledger-sheet" aria-busy={true} role="status">
        <p className="ledger-state-title">Loading task...</p>
        <p className="ledger-state-copy">
          Fetching the persisted record for this route.
        </p>
      </section>;

    final todoValue: Todo = todo;
    // The Haxe formatter does not yet understand self-closing component HXX in ternaries.
    // @formatter:off
    final inlineError: ReactChild = error != "" ? <StatusBanner
      message={error}
      tone={BannerTone.Error}
      onDismiss={() -> errorState.set("")}
    /> : null;
    // @formatter:on
    return <section className="ledger-sheet" aria-labelledby="detail-heading">
      <div className="detail-header">
        <Link to="/" className="detail-back-link">← Back</Link>
        <LedgerBadge
          label={todoValue.completed ? "Done" : "Open"}
          tone={todoValue.completed ? BadgeTone.Completed : BadgeTone.Open}
        />
      </div>
      <div>
        <h2 id="detail-heading" className="ledger-section-heading">
          Task Details
        </h2>
        <p className="ledger-subtitle">
          Edit the persisted title, flip completion state, or archive this entry.
        </p>
      </div>
      {inlineError}
      <div className="detail-meta-grid">
        <div className="detail-meta-cell">
          <span className="detail-meta-label">Record ID</span>
          <code className="detail-meta-value" data-screenshot-dynamic="true">
            {todoValue.id}
          </code>
        </div>
        <div className="detail-meta-cell">
          <span className="detail-meta-label">Created</span>
          <code className="detail-meta-value" data-screenshot-dynamic="true">
            {todoValue.createdAt}
          </code>
        </div>
        <div className="detail-meta-cell">
          <span className="detail-meta-label">Updated</span>
          <code className="detail-meta-value" data-screenshot-dynamic="true">
            {todoValue.updatedAt}
          </code>
        </div>
      </div>
      <form
        className="detail-form"
        onSubmit={event -> {
          event.preventDefault();
          onSave();
        }}
      >
        <label htmlFor="detail-title-input" className="detail-field">
          <span>Title</span>
          <input
            id="detail-title-input"
            ref={titleInputRef}
            className="ledger-input"
            value={title}
            disabled={saving}
            onChange={event -> titleState.set(event.target.value)}
            onKeyDown={event -> {
              if (event.key == "Escape")
                titleState.set(todoValue.title);
            }}
          />
        </label>
        <div className="detail-actions">
          <div className="detail-actions-primary">
            <PrettyButton
              label={saving ? "Saving..." : "Save"}
              buttonType={PrettyButtonType.Submit}
              disabled={saving}
              variant={PrettyButtonVariant.Primary}
            />
            <button
              type="button"
              className="secondary-btn"
              disabled={saving}
              onClick={() -> onToggleStatus(todoValue)}
            >
              {todoValue.completed ? "Mark open" : "Mark completed"}
            </button>
          </div>
          <PrettyButton
            label="Delete"
            onClick={() -> onDelete(todoValue.id)}
            disabled={saving}
            variant={PrettyButtonVariant.Danger}
          />
        </div>
      </form>
    </section>;
  }
}

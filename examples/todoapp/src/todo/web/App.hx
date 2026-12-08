package todo.web;

import genes.react.Element;
import genes.react.JSX.*;
import todo.extern.ReactRouter.BrowserRouter;
import todo.extern.ReactRouter.Link;
import todo.extern.ReactRouter.Route;
import todo.extern.ReactRouter.Routes;
import todo.web.ReactTypes.ReactComponent;
import todo.web.ReactTypes.ReactElement;
import todo.web.WorkspaceContext.WorkspaceProvider;
import todo.web.WorkspaceContext.densityAttribute;
import todo.web.WorkspaceContext.densityLabel;
import todo.web.WorkspaceContext.useWorkspace;
import todo.web.pages.TodoDetailPage;
import todo.web.pages.TodoListPage;

@:genes.reactComponent
function LedgerShell(): Element {
  final workspace = useWorkspace();
  final TodoListComponent: ReactComponent = TodoListPage.Component;
  final TodoDetailComponent: ReactComponent = TodoDetailPage.Component;

  return <div className="ledger-shell"
    data-density={densityAttribute(workspace.density)}>
    <a href="#main-content" className="skip-link">Skip to tasks</a>
    <header className="ledger-masthead">
      <div className="ledger-brand">
        <svg className="ledger-mark" viewBox="0 0 36 36" fill="none"
          aria-hidden={true}>
          <rect x={2} y={2} width={32} height={32} rx={8} fill="#1d1916" />
          <rect x={7} y={8} width={22} height={20} rx={3} fill="#fffdf8" />
          <path d="M11 14 H25" stroke="#ddd2be" strokeWidth={1.6} fill="none" />
          <path d="M11 18 H21" stroke="#ddd2be" strokeWidth={1.6} fill="none" />
          <path d="M11.5 23L14.2 25.5L21 19" stroke="#b83b22"
            strokeWidth={2.4} fill="none" />
        </svg>
        <div>
          <p className="ledger-kicker">Archival Task Ledger</p>
          <h1 className="ledger-title">Atelier Tasks</h1>
        </div>
      </div>
      <nav className="ledger-nav-cluster" aria-label="Workspace navigation">
        <Link to="/" className="ledger-nav-link">Home</Link>
        <button
          type="button"
          className="ledger-density-btn"
          aria-pressed={workspace.density == Compact}
          onClick={() -> workspace.toggleDensity()}
        >
          <span>Density</span>
          <span className="ledger-density-chip">
            {densityLabel(workspace.density)}
          </span>
        </button>
      </nav>
    </header>
    <main id="main-content" className="ledger-main">
      <Routes>
        <Route path="/" element={<TodoListComponent />} />
        <Route path="/todos/:id" element={<TodoDetailComponent />} />
      </Routes>
    </main>
  </div>;
}

class App {
  @:genes.reactComponent
  public static function Component(): ReactElement {
    return <WorkspaceProvider>
      <BrowserRouter>
        <LedgerShell />
      </BrowserRouter>
    </WorkspaceProvider>;
  }
}

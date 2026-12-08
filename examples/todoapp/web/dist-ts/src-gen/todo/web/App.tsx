import type {JSX} from "react"
import {BrowserRouter, Link, Route, Routes} from "react-router"
import {WorkspaceProvider, useWorkspace, WorkspaceContext_Fields_, WorkspaceDensity} from "./WorkspaceContext"
import {TodoListPage} from "./pages/TodoListPage"
import {TodoDetailPage} from "./pages/TodoDetailPage"
import {Register} from "../../genes/Register"
import type {WorkspaceContextValue} from "./WorkspaceContext"
import type {ReactComponent} from "./ReactTypes"

function Component(): JSX.Element {
	const tmp: JSX.Element = <LedgerShell />;
	const tmp1: JSX.Element = <BrowserRouter>{tmp}</BrowserRouter>;
	return <WorkspaceProvider>{tmp1}</WorkspaceProvider>;
}
export class App {
	static Component(): JSX.Element;
	static Component(): never {
		throw this;
	}
	static get __name__(): string {
		return "todo.web.App"
	}
	get __class__(): Function {
		return App
	}
}
App.Component = Component;
Register.setHxClass("todo.web.App", App);

export function LedgerShell(): JSX.Element {
	const workspace: WorkspaceContextValue = useWorkspace();
	const TodoListComponent: ReactComponent = TodoListPage.Component;
	const TodoDetailComponent: ReactComponent = TodoDetailPage.Component;
	const tmp = {"className": "ledger-shell" as const, "data-density": WorkspaceContext_Fields_.densityAttribute(workspace.density)};
	const a: JSX.Element = <a href="#main-content" className="skip-link">Skip to tasks</a>;
	const div: JSX.Element = <div className="ledger-brand"><svg className="ledger-mark" viewBox="0 0 36 36" fill="none" aria-hidden><rect x={2} y={2} width={32} height={32} rx={8} fill="#1d1916" /><rect x={7} y={8} width={22} height={20} rx={3} fill="#fffdf8" /><path d="M11 14 H25" stroke="#ddd2be" strokeWidth={1.6} fill="none" /><path d="M11 18 H21" stroke="#ddd2be" strokeWidth={1.6} fill="none" /><path d="M11.5 23L14.2 25.5L21 19" stroke="#b83b22" strokeWidth={2.4} fill="none" /></svg><div><p className="ledger-kicker">Archival Task Ledger</p><h1 className="ledger-title">Atelier Tasks</h1></div></div>;
	const tmp12: JSX.Element = <Link to="/" className="ledger-nav-link">Home</Link>;
	const tmp13 = {"type": "button" as const, "className": "ledger-density-btn" as const, "aria-pressed": workspace.density == WorkspaceDensity.Compact, "onClick": function () {
		workspace.toggleDensity();
	}};
	const span: JSX.Element = <span>Density</span>;
	const tmp15: string = WorkspaceContext_Fields_.densityLabel(workspace.density);
	const header: JSX.Element = <header className="ledger-masthead">{div}<nav className="ledger-nav-cluster" aria-label="Workspace navigation">{tmp12}<button type={tmp13.type} className={tmp13.className} aria-pressed={tmp13["aria-pressed"]} onClick={tmp13.onClick}>{span}<span className="ledger-density-chip">{tmp15}</span></button></nav></header>;
	const tmp19: JSX.Element = <Route path="/" element={<TodoListComponent />} />;
	const tmp20: JSX.Element = <Route path="/todos/:id" element={<TodoDetailComponent />} />;
	const tmp21: JSX.Element = <Routes>{tmp19}{tmp20}</Routes>;
	return <div className={tmp.className} data-density={tmp["data-density"]}>{a}{header}<main id="main-content" className="ledger-main">{tmp21}</main></div>;
}
//# sourceMappingURL=App.tsx.map

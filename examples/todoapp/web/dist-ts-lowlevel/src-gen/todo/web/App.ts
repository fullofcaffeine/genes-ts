import type {JSX} from "react"
import * as React__genes_jsx from "react"
import {BrowserRouter, Link, Route, Routes} from "react-router"
import {WorkspaceProvider, useWorkspace, WorkspaceContext_Fields_, WorkspaceDensity} from "./WorkspaceContext"
import {TodoListPage} from "./pages/TodoListPage"
import {TodoDetailPage} from "./pages/TodoDetailPage"
import {Register} from "../../genes/Register"
import type {WorkspaceContextValue} from "./WorkspaceContext"
import type {ReactComponent} from "./ReactTypes"

function Component(): JSX.Element {
	const tmp: JSX.Element = React__genes_jsx.createElement(LedgerShell, null);
	const tmp1: JSX.Element = React__genes_jsx.createElement(BrowserRouter, ({children: tmp} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof BrowserRouter> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	return React__genes_jsx.createElement(WorkspaceProvider, ({children: tmp1} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof WorkspaceProvider> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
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
	const tmp = {"__genesJsxPropName": "className", "__genesJsxPropValue": "ledger-shell" as const, "__genesJsxPropNext": {"__genesJsxPropName": "data-density", "__genesJsxPropValue": WorkspaceContext_Fields_.densityAttribute(workspace.density), "__genesJsxPropNext": {"__genesJsxPropsEnd": true}}};
	const tmp1: JSX.Element = React__genes_jsx.createElement("a", ({href: "#main-content", className: "skip-link"} satisfies (React__genes_jsx.ComponentPropsWithRef<"a"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Skip to tasks");
	const tmp2: JSX.Element = React__genes_jsx.createElement("rect", ({x: 2, y: 2, width: 32, height: 32, rx: 8, fill: "#1d1916"} satisfies (React__genes_jsx.ComponentPropsWithRef<"rect"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp3: JSX.Element = React__genes_jsx.createElement("rect", ({x: 7, y: 8, width: 22, height: 20, rx: 3, fill: "#fffdf8"} satisfies (React__genes_jsx.ComponentPropsWithRef<"rect"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp4: JSX.Element = React__genes_jsx.createElement("path", ({d: "M11 14 H25", stroke: "#ddd2be", strokeWidth: 1.6, fill: "none"} satisfies (React__genes_jsx.ComponentPropsWithRef<"path"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp5: JSX.Element = React__genes_jsx.createElement("path", ({d: "M11 18 H21", stroke: "#ddd2be", strokeWidth: 1.6, fill: "none"} satisfies (React__genes_jsx.ComponentPropsWithRef<"path"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp6: JSX.Element = React__genes_jsx.createElement("path", ({d: "M11.5 23L14.2 25.5L21 19", stroke: "#b83b22", strokeWidth: 2.4, fill: "none"} satisfies (React__genes_jsx.ComponentPropsWithRef<"path"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp7: JSX.Element = React__genes_jsx.createElement("svg", ({className: "ledger-mark", viewBox: "0 0 36 36", fill: "none", "aria-hidden": true} satisfies (React__genes_jsx.ComponentPropsWithRef<"svg"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp2, tmp3, tmp4, tmp5, tmp6);
	const tmp8: JSX.Element = React__genes_jsx.createElement("p", ({className: "ledger-kicker"} satisfies (React__genes_jsx.ComponentPropsWithRef<"p"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Archival Task Ledger");
	const tmp9: JSX.Element = React__genes_jsx.createElement("h1", ({className: "ledger-title"} satisfies (React__genes_jsx.ComponentPropsWithRef<"h1"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Atelier Tasks");
	const tmp10: JSX.Element = React__genes_jsx.createElement("div", null, tmp8, tmp9);
	const tmp11: JSX.Element = React__genes_jsx.createElement("div", ({className: "ledger-brand"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp7, tmp10);
	const tmp12: JSX.Element = React__genes_jsx.createElement(Link, ({to: "/", className: "ledger-nav-link", children: "Home"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Link> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp13 = {"__genesJsxPropName": "type", "__genesJsxPropValue": "button" as const, "__genesJsxPropNext": {"__genesJsxPropName": "className", "__genesJsxPropValue": "ledger-density-btn" as const, "__genesJsxPropNext": {"__genesJsxPropName": "aria-pressed", "__genesJsxPropValue": workspace.density == WorkspaceDensity.Compact, "__genesJsxPropNext": {"__genesJsxPropName": "onClick", "__genesJsxPropValue": function () {
		workspace.toggleDensity();
	}, "__genesJsxPropNext": {"__genesJsxPropsEnd": true}}}}};
	const tmp14: JSX.Element = React__genes_jsx.createElement("span", null, "Density");
	const tmp15: string = WorkspaceContext_Fields_.densityLabel(workspace.density);
	const tmp16: JSX.Element = React__genes_jsx.createElement("button", ({type: tmp13.__genesJsxPropValue, className: tmp13.__genesJsxPropNext.__genesJsxPropValue, "aria-pressed": tmp13.__genesJsxPropNext.__genesJsxPropNext.__genesJsxPropValue, onClick: tmp13.__genesJsxPropNext.__genesJsxPropNext.__genesJsxPropNext.__genesJsxPropValue} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp14, React__genes_jsx.createElement("span", ({className: "ledger-density-chip"} satisfies (React__genes_jsx.ComponentPropsWithRef<"span"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp15));
	const tmp17: JSX.Element = React__genes_jsx.createElement("nav", ({className: "ledger-nav-cluster", "aria-label": "Workspace navigation"} satisfies (React__genes_jsx.ComponentPropsWithRef<"nav"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp12, tmp16);
	const tmp18: JSX.Element = React__genes_jsx.createElement("header", ({className: "ledger-masthead"} satisfies (React__genes_jsx.ComponentPropsWithRef<"header"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp11, tmp17);
	const tmp19: JSX.Element = React__genes_jsx.createElement(Route, ({path: "/", element: React__genes_jsx.createElement(TodoListComponent, null)} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Route> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp20: JSX.Element = React__genes_jsx.createElement(Route, ({path: "/todos/:id", element: React__genes_jsx.createElement(TodoDetailComponent, null)} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Route> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp21: JSX.Element = React__genes_jsx.createElement(Routes, ({children: [tmp19, tmp20]} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Routes> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	return React__genes_jsx.createElement("div", ({className: tmp.__genesJsxPropValue, "data-density": tmp.__genesJsxPropNext.__genesJsxPropValue} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp1, tmp18, React__genes_jsx.createElement("main", ({id: "main-content", className: "ledger-main"} satisfies (React__genes_jsx.ComponentPropsWithRef<"main"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp21));
}

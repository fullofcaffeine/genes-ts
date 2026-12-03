import type {JSX} from "react"
import * as React__genes_jsx from "react"
import __genes_import_Button from "./components/Button.js"
import {renderToStaticMarkup as __genes_import_renderToStaticMarkup} from "react-dom/server"
import {Exception} from "./haxe/Exception.js"
import {createSignal as __genes_import_createSignal, createMemo as __genes_import_createMemo} from "./runtime/signals.js"
import __genes_import_Status from "./components/Status.js"
import {Register} from "./genes/Register.js"

export type StringAccessor = (() => string)

export type StringSignal = {
	get: StringAccessor,
	set: (arg0: string) => void
}

export type CreateMemo = ((arg0: StringAccessor) => StringAccessor)

export type StatusProps = {
	children?: JSX.Element | null,
	label: string,
	value: string
}

export type RequiredChildProps = {
	children: JSX.Element
}

export type BroadNodeProps = {
	children: React.ReactNode
}

export type GenericValueProps<T> = {
	render: (arg0: T) => string,
	value: T
}

/**
 * Models target-owned property spellings that are not legal Haxe identifiers.
 *
 * `@:native` keeps author code and component bodies type-safe through
 * `ariaControls` and `onValue`, while HXX and emitted object fields use the
 * external `aria-controls` and `on-value` names.
 */
export type NativeFieldProps = {
	"aria-controls": string,
	key?: import('react').Key | null,
	"on-value": (arg0: string) => void
}

/**
 * Base properties inherited by an extern component contract.
 */
export interface InheritedBaseProps {
	label: string;
	onSelect: ((arg0: import('react').MouseEvent<HTMLElement>) => void);
}
export const InheritedBaseProps = function() {};
InheritedBaseProps.__isInterface__ = true;

/**
 * Proves that HXX reads inherited fields, not only fields declared here.
 */
export interface InheritedCardProps extends InheritedBaseProps {
	tone: string;
}
export const InheritedCardProps = function() {};
InheritedCardProps.__isInterface__ = true;

/**
 * Positive React HXX fixture shared by typed TSX and createElement profiles.
 *
 * It proves local, imported, aliased, generic, and inherited component
 * contracts alongside intrinsic props, callbacks, spreads, and children. The
 * harness type-checks and executes the generated output.
 */
export class Main {
	declare static jsxEvaluationOrder: string[];
	static syncFormAction(data: globalThis.FormData): void {
		data.has("title");
	}
	static asyncFormAction(data: globalThis.FormData): globalThis.Promise<void> {
		data.has("title");
		return globalThis.Promise.resolve();
	}
	static main(): void {
		const title: string = "Hi";
		const standardAnchorHandler: ((arg0: import('react').MouseEvent<HTMLAnchorElement>) => void) = function (event: import('react').MouseEvent<HTMLAnchorElement>) {
			event.preventDefault();
		};
		const Button: ((arg0: {
			label: string
		}) => JSX.Element) = __genes_import_Button;
		const el: JSX.Element = React__genes_jsx.createElement("span", null, 2);
		const el1: JSX.Element = React__genes_jsx.createElement("div", ({className: "root", "data-test-id": "x"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), title, el);
		const renderToStaticMarkup: ((arg0: JSX.Element) => string) = __genes_import_renderToStaticMarkup;
		const html: string = renderToStaticMarkup(el1);
		if (html != "<div class=\"root\" data-test-id=\"x\">Hi<span>2</span></div>") {
			throw Exception.thrown("Unexpected HTML: " + html);
		};
		const buttonEl: JSX.Element = React__genes_jsx.createElement(Button, ({label: "Save"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Button> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const buttonHtml: string = renderToStaticMarkup(buttonEl);
		if (buttonHtml != "<button>Save</button>") {
			throw Exception.thrown("Unexpected button HTML: " + buttonHtml);
		};
		const AliasedButton: ((arg0: {
			label: string
		}) => JSX.Element) = Button;
		const aliasHtml: string = renderToStaticMarkup(React__genes_jsx.createElement(AliasedButton, ({label: "Alias"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof AliasedButton> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (aliasHtml != "<button>Alias</button>") {
			throw Exception.thrown("Unexpected alias HTML: " + aliasHtml);
		};
		const TypedButton: import('react').ComponentType<{
			label: string
		}> = __genes_import_Button;
		const typedButtonHtml: string = renderToStaticMarkup(React__genes_jsx.createElement(TypedButton, ({label: "Typed", key: 1.5} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof TypedButton> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (typedButtonHtml != "<button>Typed</button>") {
			throw Exception.thrown("Unexpected typed button HTML: " + typedButtonHtml);
		};
		const divProps: {
			className: string,
			id: string
		} = {"className": "spread", "id": "x"};
		const divWithSpread: JSX.Element = React__genes_jsx.createElement("div", ({...divProps} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Z");
		const divWithSpreadHtml: string = renderToStaticMarkup(divWithSpread);
		if (divWithSpreadHtml != "<div class=\"spread\" id=\"x\">Z</div>") {
			throw Exception.thrown("Unexpected spread HTML: " + divWithSpreadHtml);
		};
		const buttonProps: {
			label: string
		} = {"label": "Spread"};
		const buttonSpreadEl: JSX.Element = React__genes_jsx.createElement(Button, ({...buttonProps} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Button> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const buttonSpreadHtml: string = renderToStaticMarkup(buttonSpreadEl);
		if (buttonSpreadHtml != "<button>Spread</button>") {
			throw Exception.thrown("Unexpected spread button HTML: " + buttonSpreadHtml);
		};
		const createSignal: ((arg0: string) => StringSignal) = __genes_import_createSignal;
		const createMemo: CreateMemo = __genes_import_createMemo;
		const Status: ((arg0: StatusProps) => JSX.Element) = __genes_import_Status;
		const count: StringSignal = createSignal("1");
		count.set("2");
		const summary: StringAccessor = createMemo(function () {
			return "items:" + count.get();
		});
		const statusEl = {"__genesJsxPropName": "label", "__genesJsxPropValue": "Count" as const, "__genesJsxPropNext": {"__genesJsxPropName": "value", "__genesJsxPropValue": summary(), "__genesJsxPropNext": {"__genesJsxPropsEnd": true}}};
		const statusEl1: string = count.get();
		const statusEl2: JSX.Element = React__genes_jsx.createElement(Status, ({label: statusEl.__genesJsxPropValue, value: statusEl.__genesJsxPropNext.__genesJsxPropValue} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Status> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), React__genes_jsx.createElement("span", null, statusEl1));
		const statusHtml: string = renderToStaticMarkup(statusEl2);
		if (statusHtml != "<section data-label=\"Count\"><strong>items:2</strong><span>2</span></section>") {
			throw Exception.thrown("Unexpected status HTML: " + statusHtml);
		};
		const GenericInt: ((arg0: GenericValueProps<number>) => JSX.Element) = Main.GenericValue;
		const genericHtml: string = renderToStaticMarkup(React__genes_jsx.createElement(GenericInt, ({value: 7, render: function (value: number) {
			return "n:" + value;
		}} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof GenericInt> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (genericHtml != "<span>n:7</span>") {
			throw Exception.thrown("Unexpected generic HTML: " + genericHtml);
		};
		const directGenericHtml: string = renderToStaticMarkup(React__genes_jsx.createElement<GenericValueProps<number>>(Main.GenericValue, ({value: 8, render: function (value: number) {
			return "n:" + value;
		}} satisfies (GenericValueProps<number> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (directGenericHtml != "<span>n:8</span>") {
			throw Exception.thrown("Unexpected direct generic HTML: " + directGenericHtml);
		};
		const broadHandler: ((arg0: import('react').SyntheticEvent<HTMLElement>) => void) = function (event: import('react').SyntheticEvent<HTMLElement>) {
			event.preventDefault();
		};
		const inheritedHtml: string = renderToStaticMarkup(React__genes_jsx.createElement(Main.InheritedCard, ({label: "Inherited", tone: "warm", onSelect: broadHandler} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Main.InheritedCard> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (inheritedHtml != "<aside data-tone=\"warm\">Inherited</aside>") {
			throw Exception.thrown("Unexpected inherited component HTML: " + inheritedHtml);
		};
		let namedNativeValue: string = "";
		const nativeFieldHtml: string = renderToStaticMarkup(React__genes_jsx.createElement(Main.NativeField, ({key: "native-field", "aria-controls": "named-panel", "on-value": function (value: string) {
			namedNativeValue = value;
		}} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Main.NativeField> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (nativeFieldHtml != "<section aria-controls=\"named-panel\">named-panel</section>") {
			throw Exception.thrown("Unexpected native-field component HTML: " + nativeFieldHtml);
		};
		if (namedNativeValue != "named-panel") {
			throw Exception.thrown("Unexpected native-field callback value: " + namedNativeValue);
		};
		let spreadNativeValue: string = "";
		const nativeFieldProps: NativeFieldProps = {"aria-controls": "spread-panel", "on-value": function (value: string) {
			spreadNativeValue = value;
		}};
		const nativeFieldSpreadHtml: string = renderToStaticMarkup(React__genes_jsx.createElement(Main.NativeField, ({...nativeFieldProps} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Main.NativeField> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (nativeFieldSpreadHtml != "<section aria-controls=\"spread-panel\">spread-panel</section>") {
			throw Exception.thrown("Unexpected native-field spread HTML: " + nativeFieldSpreadHtml);
		};
		if (spreadNativeValue != "spread-panel") {
			throw Exception.thrown("Unexpected native-field spread callback value: " + spreadNativeValue);
		};
		const requiredChildHtml: JSX.Element = React__genes_jsx.createElement("strong", null, "required");
		const requiredChildHtml1: string = renderToStaticMarkup(React__genes_jsx.createElement(Main.RequiredChild, ({children: requiredChildHtml} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Main.RequiredChild> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (requiredChildHtml1 != "<section><strong>required</strong></section>") {
			throw Exception.thrown("Unexpected required child HTML: " + requiredChildHtml1);
		};
		const broadNodeHtml: JSX.Element = React__genes_jsx.createElement("strong", ({key: "broad-element"} satisfies (React__genes_jsx.ComponentPropsWithRef<"strong"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "element child");
		const broadNodeHtml1: string = renderToStaticMarkup(React__genes_jsx.createElement(Main.BroadNode, ({children: ["text child", broadNodeHtml]} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Main.BroadNode> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (broadNodeHtml1 != "<section>text child<strong>element child</strong></section>") {
			throw Exception.thrown("Unexpected broad node HTML: " + broadNodeHtml1);
		};
		const booleanAndArrayHtml: string = renderToStaticMarkup(React__genes_jsx.createElement("button", ({disabled: true, "aria-pressed": true} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), ["A", "B"]));
		if (booleanAndArrayHtml != "<button disabled=\"\" aria-pressed=\"true\">AB</button>") {
			throw Exception.thrown("Unexpected boolean/array HTML: " + booleanAndArrayHtml);
		};
		const stringFormAction: JSX.Element = React__genes_jsx.createElement("form", ({action: "/save"} satisfies (React__genes_jsx.ComponentPropsWithRef<"form"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const syncFormActionElement: JSX.Element = React__genes_jsx.createElement("form", ({action: Main.syncFormAction} satisfies (React__genes_jsx.ComponentPropsWithRef<"form"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const asyncFormActionElement: JSX.Element = React__genes_jsx.createElement("form", ({action: Main.asyncFormAction} satisfies (React__genes_jsx.ComponentPropsWithRef<"form"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const contextualFormAction: JSX.Element = React__genes_jsx.createElement("form", ({action: function (formData: FormData) {
			formData.has("title");
		}} satisfies (React__genes_jsx.ComponentPropsWithRef<"form"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const buttonFormAction: JSX.Element = React__genes_jsx.createElement("button", ({formAction: Main.syncFormAction} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Save");
		const inputFormAction: JSX.Element = React__genes_jsx.createElement("input", ({type: "submit", formAction: Main.asyncFormAction} satisfies (React__genes_jsx.ComponentPropsWithRef<"input"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const dashPattern: string = "8 4";
		const dashOffset: number = 2.5;
		const dashedCircleHtml: JSX.Element = React__genes_jsx.createElement("circle", ({cx: 5, cy: 5, r: 4, strokeDasharray: dashPattern, strokeDashoffset: dashOffset} satisfies (React__genes_jsx.ComponentPropsWithRef<"circle"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const dashedCircleHtml1: string = renderToStaticMarkup(React__genes_jsx.createElement("svg", ({viewBox: "0 0 10 10"} satisfies (React__genes_jsx.ComponentPropsWithRef<"svg"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), dashedCircleHtml));
		if (dashedCircleHtml1 != "<svg viewBox=\"0 0 10 10\"><circle cx=\"5\" cy=\"5\" r=\"4\" stroke-dasharray=\"8 4\" stroke-dashoffset=\"2.5\"></circle></svg>") {
			throw Exception.thrown("Unexpected dashed SVG HTML: " + dashedCircleHtml1);
		};
		const listHtml: string = renderToStaticMarkup(Main.renderChildList("ready", "queued"));
		if (listHtml != "<div><span>ready</span><strong>queued</strong><button>Save</button><em>done</em><span>ready:1</span><strong>queued:2</strong><span>ready:3</span><strong>queued:4</strong><span>ready:5</span><strong>queued:6</strong><span>ready:7</span><strong>queued:8</strong></div>") {
			throw Exception.thrown("Unexpected list HTML: " + listHtml);
		};
		const loweredHtml: string = renderToStaticMarkup(Main.renderLoweredChildList("ready", "queued"));
		if (loweredHtml != "<div><span>ready</span><strong>queued</strong><em>done</em><span>ready:1</span><strong>queued:2</strong></div>") {
			throw Exception.thrown("Unexpected lowered list HTML: " + loweredHtml);
		};
		Main.jsxEvaluationOrder = [];
		const orderedHtml: string = renderToStaticMarkup(Main.renderOrderedChildList());
		if (orderedHtml != "<div data-order=\"parent\"><span>first</span><strong>second</strong></div>") {
			throw Exception.thrown("Unexpected ordered HTML: " + orderedHtml);
		};
		if (Main.jsxEvaluationOrder.join(">") != "parent>first>second") {
			throw Exception.thrown("Unexpected JSX evaluation order: " + Main.jsxEvaluationOrder.join(">"));
		};
		const authoredChildHtml: string = renderToStaticMarkup(Main.renderAuthoredChild("named"));
		if (authoredChildHtml != "<div><span>named</span></div>") {
			throw Exception.thrown("Unexpected authored child HTML: " + authoredChildHtml);
		};
		const sharedChildHtml: string = renderToStaticMarkup(Main.renderSharedChild("shared"));
		if (sharedChildHtml != "<div><span>shared</span><span>shared</span></div>") {
			throw Exception.thrown("Unexpected shared child HTML: " + sharedChildHtml);
		};
		const frag: JSX.Element = React__genes_jsx.createElement(React__genes_jsx.Fragment, null, React__genes_jsx.createElement("span", null, "A"), React__genes_jsx.createElement("span", null, "B"));
		const fragHtml: string = renderToStaticMarkup(frag);
		if (fragHtml != "<span>A</span><span>B</span>") {
			throw Exception.thrown("Unexpected fragment HTML: " + fragHtml);
		};
		const contextualClick: JSX.Element = React__genes_jsx.createElement("button", ({onClick: function (event: import('react').MouseEvent<HTMLButtonElement>) {
			event.preventDefault();
		}} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Contextual");
		renderToStaticMarkup(contextualClick);
		const contextualAnchor: JSX.Element = React__genes_jsx.createElement("a", ({onClick: function (event: import('react').MouseEvent<HTMLAnchorElement>) {
			event.currentTarget.download = "report.csv";
			event.currentTarget.rel = "noopener";
			event.currentTarget.protocol = "https:";
			event.currentTarget.focus();
		}} satisfies (React__genes_jsx.ComponentPropsWithRef<"a"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Download");
		renderToStaticMarkup(contextualAnchor);
		renderToStaticMarkup(React__genes_jsx.createElement("a", ({onClick: standardAnchorHandler} satisfies (React__genes_jsx.ComponentPropsWithRef<"a"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Standard DOM"));
		const compatibleAnchorHandler: ((arg0: import('react').MouseEvent<HTMLAnchorElement>) => void) = function (event: import('react').MouseEvent<HTMLAnchorElement>) {
			event.preventDefault();
		};
		renderToStaticMarkup(React__genes_jsx.createElement("a", ({onClick: compatibleAnchorHandler} satisfies (React__genes_jsx.ComponentPropsWithRef<"a"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Compatible"));
		const absentHref: string | undefined = undefined;
		const absentHrefHtml: string = renderToStaticMarkup(React__genes_jsx.createElement("a", ({href: absentHref} satisfies (React__genes_jsx.ComponentPropsWithRef<"a"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Absent href"));
		if (absentHrefHtml != "<a>Absent href</a>") {
			throw Exception.thrown("Unexpected absent href HTML: " + absentHrefHtml);
		};
		const contextualInput: JSX.Element = React__genes_jsx.createElement("input", ({onChange: function (event: import('react').ChangeEvent<HTMLInputElement>) {
			console.log("tests/genes-ts/snapshot/react/src/Main.hx:309:",event.target.value);
			event.target.select();
			event.target.setSelectionRange(0, 0);
		}} satisfies (React__genes_jsx.ComponentPropsWithRef<"input"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		renderToStaticMarkup(contextualInput);
		const okHandler: (() => void) = function () {
			return;
		};
		const okClick: JSX.Element = React__genes_jsx.createElement("button", ({onClick: okHandler} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Click");
		renderToStaticMarkup(okClick);
		const ignoredEvent: JSX.Element = React__genes_jsx.createElement("button", ({onClick: function () {
			return "ignored";
		}} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "Ignored");
		renderToStaticMarkup(ignoredEvent);
		const optionalChildren: MainOptionalSpreadChildProps = {};
		const optionalChildSpreadHtml: JSX.Element = React__genes_jsx.createElement("strong", null, "nested child");
		const optionalChildSpreadHtml1: string = renderToStaticMarkup(React__genes_jsx.createElement(Main.RequiredChild, ({...optionalChildren, children: optionalChildSpreadHtml} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Main.RequiredChild> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (optionalChildSpreadHtml1 != "<section><strong>nested child</strong></section>") {
			throw Exception.thrown("Unexpected optional child spread HTML: " + optionalChildSpreadHtml1);
		};
		const previousChild: JSX.Element = React__genes_jsx.createElement("em", null, "spread child");
		const presentOptionalChildren: MainOptionalSpreadChildProps = {"children": previousChild};
		const optionalChildOverrideHtml: JSX.Element = React__genes_jsx.createElement("strong", null, "nested child");
		const optionalChildOverrideHtml1: string = renderToStaticMarkup(React__genes_jsx.createElement(Main.RequiredChild, ({...presentOptionalChildren, children: optionalChildOverrideHtml} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Main.RequiredChild> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (optionalChildOverrideHtml1 != "<section><strong>nested child</strong></section>") {
			throw Exception.thrown("Unexpected optional child override HTML: " + optionalChildOverrideHtml1);
		};
		const childArray: JSX.Element[] = [React__genes_jsx.createElement("em", ({key: "array-a"} satisfies (React__genes_jsx.ComponentPropsWithRef<"em"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "array A"), React__genes_jsx.createElement("strong", ({key: "array-b"} satisfies (React__genes_jsx.ComponentPropsWithRef<"strong"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "array B")];
		const arrayValueChildHtml: string = renderToStaticMarkup(React__genes_jsx.createElement(Main.RequiredChildList, ({children: childArray} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Main.RequiredChildList> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (arrayValueChildHtml != "<section><em>array A</em><strong>array B</strong></section>") {
			throw Exception.thrown("Unexpected array-valued child HTML: " + arrayValueChildHtml);
		};
		const optionalChildList: MainOptionalSpreadChildListProps = {};
		const multipleRequiredChildrenHtml: JSX.Element = React__genes_jsx.createElement("em", ({key: "nested-a"} satisfies (React__genes_jsx.ComponentPropsWithRef<"em"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "nested A");
		const multipleRequiredChildrenHtml1: JSX.Element = React__genes_jsx.createElement("strong", ({key: "nested-b"} satisfies (React__genes_jsx.ComponentPropsWithRef<"strong"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "nested B");
		const multipleRequiredChildrenHtml2: string = renderToStaticMarkup(React__genes_jsx.createElement(Main.RequiredChildList, ({...optionalChildList, children: [multipleRequiredChildrenHtml, multipleRequiredChildrenHtml1]} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Main.RequiredChildList> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined }))));
		if (multipleRequiredChildrenHtml2 != "<section><em>nested A</em><strong>nested B</strong></section>") {
			throw Exception.thrown("Unexpected multiple required children HTML: " + multipleRequiredChildrenHtml2);
		};
	}
	static renderChildList(first: string, second: string): JSX.Element {
		const Button: ((arg0: {
			label: string
		}) => JSX.Element) = __genes_import_Button;
		const tmp: JSX.Element = React__genes_jsx.createElement("span", null, first);
		const tmp1: JSX.Element = React__genes_jsx.createElement("strong", null, second);
		const tmp2: JSX.Element = React__genes_jsx.createElement(Button, ({label: "Save"} satisfies (React__genes_jsx.ComponentPropsWithRef<typeof Button> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
		const tmp3: JSX.Element = React__genes_jsx.createElement("em", null, "done");
		const tmp4: JSX.Element = React__genes_jsx.createElement("span", null, first + ":1");
		const tmp5: JSX.Element = React__genes_jsx.createElement("strong", null, second + ":2");
		const tmp6: JSX.Element = React__genes_jsx.createElement("span", null, first + ":3");
		const tmp7: JSX.Element = React__genes_jsx.createElement("strong", null, second + ":4");
		const tmp8: JSX.Element = React__genes_jsx.createElement("span", null, first + ":5");
		const tmp9: JSX.Element = React__genes_jsx.createElement("strong", null, second + ":6");
		const tmp10: JSX.Element = React__genes_jsx.createElement("span", null, first + ":7");
		const tmp11: JSX.Element = React__genes_jsx.createElement("strong", null, second + ":8");
		return React__genes_jsx.createElement("div", null, tmp, tmp1, tmp2, tmp3, tmp4, tmp5, tmp6, tmp7, tmp8, tmp9, tmp10, tmp11);
	}

	/**
	 * Keeps effectful values in explicit sequence while source JSX recovers the
	 * pure nested element tree around those already-evaluated locals.
	 */
	static renderOrderedChildList(): JSX.Element {
		const tmp = {"__genesJsxPropName": "data-order", "__genesJsxPropValue": Main.recordJsxEvaluation("parent"), "__genesJsxPropNext": {"__genesJsxPropsEnd": true}};
		const tmp1: string = Main.recordJsxEvaluation("first");
		const tmp2: JSX.Element = React__genes_jsx.createElement("span", null, tmp1);
		const tmp3: string = Main.recordJsxEvaluation("second");
		return React__genes_jsx.createElement("div", ({"data-order": tmp.__genesJsxPropValue} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp2, React__genes_jsx.createElement("strong", null, tmp3));
	}

	/**
	 * One-use authored locals remain visible even when their value is pure.
	 */
	static renderAuthoredChild(label: string): JSX.Element {
		const child: JSX.Element = React__genes_jsx.createElement("span", null, label);
		return React__genes_jsx.createElement("div", null, child);
	}

	/**
	 * Shared JSX values retain one declaration and two reads.
	 */
	static renderSharedChild(label: string): JSX.Element {
		const child: JSX.Element = React__genes_jsx.createElement("span", null, label);
		return React__genes_jsx.createElement("div", null, child, child);
	}
	static recordJsxEvaluation(label: string): string {
		Main.jsxEvaluationOrder.push(label);
		return label;
	}
	static GenericValue<T>(props: GenericValueProps<T>): JSX.Element {
		const tmp: string = props.render(props.value);
		return React__genes_jsx.createElement("span", null, tmp);
	}
	static InheritedCard(props: InheritedCardProps): JSX.Element {
		return React__genes_jsx.createElement("aside", ({"data-tone": props.tone, onClick: props.onSelect} satisfies (React__genes_jsx.ComponentPropsWithRef<"aside"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), props.label);
	}
	static NativeField(props: NativeFieldProps): JSX.Element {
		props["on-value"](props["aria-controls"]);
		return React__genes_jsx.createElement("section", ({"aria-controls": props["aria-controls"]} satisfies (React__genes_jsx.ComponentPropsWithRef<"section"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), props["aria-controls"]);
	}
	static RequiredChild(props: RequiredChildProps): JSX.Element {
		return React__genes_jsx.createElement("section", null, props.children);
	}
	static BroadNode(props: BroadNodeProps): JSX.Element {
		return React__genes_jsx.createElement("section", null, props.children);
	}

	/**
	 * Renders the ordered array required by this component contract.
	 */
	static RequiredChildList(props: MainRequiredChildListProps): JSX.Element {
		return React__genes_jsx.createElement("section", null, props.children);
	}
	static renderLoweredChildList(first: string, second: string): JSX.Element {
		const tmp: JSX.Element = React__genes_jsx.createElement("span", null, first);
		const tmp1: JSX.Element = React__genes_jsx.createElement("strong", null, second);
		const tmp2: JSX.Element = React__genes_jsx.createElement("em", null, "done");
		const tmp3: JSX.Element = React__genes_jsx.createElement("span", null, first + ":1");
		const tmp4: JSX.Element = React__genes_jsx.createElement("strong", null, second + ":2");
		return React__genes_jsx.createElement("div", null, tmp, tmp1, tmp2, tmp3, tmp4);
	}
	static get __name__(): string {
		return "Main"
	}
	get __class__(): Function {
		return Main
	}
}
Register.setHxClass("Main", Main);


Main.jsxEvaluationOrder = []
/**
 * Property bag proving that an HXX spread may omit `children`.
 *
 * `@:optional` allows omission in Haxe, which is the presence fact exercised
 * here. `@:ts.optional` is deliberately absent because it controls the
 * generated value's null/undefined spelling, not whether the field can be
 * missing. Nested HXX content must be the required child's final value whether
 * this spread omits `children` or supplies an older value.
 */
export type MainOptionalSpreadChildProps = {
	children?: JSX.Element | null
}

/**
 * Component contract that requires an array rather than one scalar child.
 */
export type MainRequiredChildListProps = {
	children: JSX.Element[]
}

/**
 * Optional spread counterpart used before several nested children.
 */
export type MainOptionalSpreadChildListProps = {
	children?: JSX.Element[] | null
}

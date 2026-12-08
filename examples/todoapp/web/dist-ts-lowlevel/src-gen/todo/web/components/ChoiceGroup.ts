import type {JSX} from "react"
import * as React__genes_jsx from "react"
import {Register} from "../../../genes/Register"

export type ChoiceGroupProps<T> = {
	ariaLabel: string,
	getCount: (arg0: T) => number,
	getKey: (arg0: T) => string,
	getLabel: (arg0: T) => string,
	isSelected: (arg0: T) => boolean,
	items: T[],
	onSelect: (arg0: T) => void
}

/**
 * Generic selectable pill group that gives callers contextual callback typing.
 *
 * Call sites supply `items: Array<T>` once and Haxe infers `T` for `getKey`,
 * `getLabel`, `getCount`, `isSelected`, and `onSelect` before TSX or classic
 * JavaScript output is emitted.
 */
export class ChoiceGroup {
	static View<T>(props: ChoiceGroupProps<T>): JSX.Element {
		const _g: JSX.Element[] = [];
		let _g1: number = 0;
		const _g2: T[] = props.items;
		while (_g1 < _g2.length) {
			const item: T = (_g2[_g1] as T);
			++_g1;
			const selected: boolean = props.isSelected(item);
			const tmp = {"__genesJsxPropName": "key", "__genesJsxPropValue": props.getKey(item), "__genesJsxPropNext": {"__genesJsxPropName": "type", "__genesJsxPropValue": "button" as const, "__genesJsxPropNext": {"__genesJsxPropName": "className", "__genesJsxPropValue": "choice-pill" as const, "__genesJsxPropNext": {"__genesJsxPropName": "aria-pressed", "__genesJsxPropValue": selected, "__genesJsxPropNext": {"__genesJsxPropName": "onClick", "__genesJsxPropValue": function () {
				props.onSelect(item);
			}, "__genesJsxPropNext": {"__genesJsxPropsEnd": true}}}}}};
			const tmp1: string = props.getLabel(item);
			const tmp2: JSX.Element = React__genes_jsx.createElement("span", null, tmp1);
			const tmp3: number = props.getCount(item);
			_g.push(React__genes_jsx.createElement("button", ({key: tmp.__genesJsxPropValue, type: tmp.__genesJsxPropNext.__genesJsxPropValue, className: tmp.__genesJsxPropNext.__genesJsxPropNext.__genesJsxPropValue, "aria-pressed": tmp.__genesJsxPropNext.__genesJsxPropNext.__genesJsxPropNext.__genesJsxPropValue, onClick: tmp.__genesJsxPropNext.__genesJsxPropNext.__genesJsxPropNext.__genesJsxPropNext.__genesJsxPropValue} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp2, React__genes_jsx.createElement("span", ({className: "choice-count"} satisfies (React__genes_jsx.ComponentPropsWithRef<"span"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp3)));
		};
		const buttons: JSX.Element[] = _g;
		return React__genes_jsx.createElement("div", ({className: "choice-group", role: "group", "aria-label": props.ariaLabel} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), buttons);
	}
	static get __name__(): string {
		return "todo.web.components.ChoiceGroup"
	}
	get __class__(): Function {
		return ChoiceGroup
	}
}
Register.setHxClass("todo.web.components.ChoiceGroup", ChoiceGroup);

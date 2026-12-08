import type {JSX} from "react"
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
			const tmp = {"key": props.getKey(item), "type": "button" as const, "className": "choice-pill" as const, "aria-pressed": selected, "onClick": function () {
				props.onSelect(item);
			}};
			const tmp1: string = props.getLabel(item);
			const span: JSX.Element = <span>{tmp1}</span>;
			const tmp3: number = props.getCount(item);
			_g.push(<button key={tmp.key} type={tmp.type} className={tmp.className} aria-pressed={tmp["aria-pressed"]} onClick={tmp.onClick}>{span}<span className="choice-count">{tmp3}</span></button>);
		};
		const buttons: JSX.Element[] = _g;
		return <div className="choice-group" role="group" aria-label={props.ariaLabel}>{buttons}</div>;
	}
	static get __name__(): string {
		return "todo.web.components.ChoiceGroup"
	}
	get __class__(): Function {
		return ChoiceGroup
	}
}
Register.setHxClass("todo.web.components.ChoiceGroup", ChoiceGroup);

//# sourceMappingURL=ChoiceGroup.tsx.map

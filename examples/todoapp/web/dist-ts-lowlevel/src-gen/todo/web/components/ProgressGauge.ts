import type {JSX} from "react"
import * as React__genes_jsx from "react"
import {Register} from "../../../genes/Register"

export type ProgressGaugeProps = {
	completed: number,
	total: number
}

export function ProgressGauge(props: ProgressGaugeProps): JSX.Element {
	const radius: number = 17.0;
	const circumference: number = 2.0 * Math.PI * radius;
	const ratio: number = (props.total == 0) ? 0.0 : props.completed / props.total;
	const percent: number = Math.round(ratio * 100.0);
	const dashOffset: number = circumference * (1.0 - ratio);
	const tmp: JSX.Element = React__genes_jsx.createElement("circle", ({cx: 22, cy: 22, r: 17, fill: "none", stroke: "#ddd2be", strokeWidth: 4} satisfies (React__genes_jsx.ComponentPropsWithRef<"circle"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp1: JSX.Element = React__genes_jsx.createElement("circle", ({cx: 22, cy: 22, r: 17, fill: "none", stroke: "#235843", strokeWidth: 4, strokeDasharray: circumference, strokeDashoffset: dashOffset, transform: "rotate(-90 22 22)"} satisfies (React__genes_jsx.ComponentPropsWithRef<"circle"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })));
	const tmp2: JSX.Element = React__genes_jsx.createElement("svg", ({className: "ledger-progress-ring", viewBox: "0 0 44 44", "aria-hidden": true} satisfies (React__genes_jsx.ComponentPropsWithRef<"svg"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp, tmp1);
	const tmp3: JSX.Element = React__genes_jsx.createElement("span", ({className: "ledger-progress-percent", "data-testid": "progress-percent"} satisfies (React__genes_jsx.ComponentPropsWithRef<"span"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "" + percent + "%");
	const tmp4: JSX.Element = React__genes_jsx.createElement("span", ({className: "ledger-progress-caption"} satisfies (React__genes_jsx.ComponentPropsWithRef<"span"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), "" + props.completed + " of " + props.total + " done");
	const tmp5: JSX.Element = React__genes_jsx.createElement("div", ({className: "ledger-progress-figures"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp3, tmp4);
	return React__genes_jsx.createElement("div", ({className: "ledger-progress-card", "aria-label": "Task completion progress"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), tmp2, tmp5);
}

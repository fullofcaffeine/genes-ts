import type {JSX} from "react"
import * as React__genes_jsx from "react"
import {Register} from "../../../genes/Register"

export type LedgerBadgeProps = {
	label: string,
	tone?: 'neutral' | 'open' | 'completed' | 'danger' | null
}

export function LedgerBadge(props: LedgerBadgeProps): JSX.Element {
	const tone: 'neutral' | 'open' | 'completed' | 'danger' = (((props.tone ?? null) != null) ? (props.tone!) : "neutral" as 'neutral' | 'open' | 'completed' | 'danger');
	return React__genes_jsx.createElement("span", ({className: "ledger-badge", "data-tone": tone} satisfies (React__genes_jsx.ComponentPropsWithRef<"span"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), props.label);
}

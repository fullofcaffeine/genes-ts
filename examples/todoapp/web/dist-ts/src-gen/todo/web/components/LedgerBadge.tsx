import type {JSX} from "react"
import {Register} from "../../../genes/Register"

export type LedgerBadgeProps = {
	label: string,
	tone?: 'neutral' | 'open' | 'completed' | 'danger' | null
}

export function LedgerBadge(props: LedgerBadgeProps): JSX.Element {
	const tone: 'neutral' | 'open' | 'completed' | 'danger' = (((props.tone ?? null) != null) ? (props.tone!) : "neutral" as 'neutral' | 'open' | 'completed' | 'danger');
	return <span className="ledger-badge" data-tone={tone}>{props.label}</span>;
}
//# sourceMappingURL=LedgerBadge.tsx.map

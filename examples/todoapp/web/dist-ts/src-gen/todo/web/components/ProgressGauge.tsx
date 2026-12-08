import type {JSX} from "react"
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
	const svg: JSX.Element = <svg className="ledger-progress-ring" viewBox="0 0 44 44" aria-hidden><circle cx={22} cy={22} r={17} fill="none" stroke="#ddd2be" strokeWidth={4} /><circle cx={22} cy={22} r={17} fill="none" stroke="#235843" strokeWidth={4} strokeDasharray={circumference} strokeDashoffset={dashOffset} transform="rotate(-90 22 22)" /></svg>;
	const span: JSX.Element = <span className="ledger-progress-percent" data-testid="progress-percent">{"" + percent + "%"}</span>;
	const span_1: JSX.Element = <span className="ledger-progress-caption">{"" + props.completed + " of " + props.total + " done"}</span>;
	return <div className="ledger-progress-card" aria-label="Task completion progress">{svg}<div className="ledger-progress-figures">{span}{span_1}</div></div>;
}
//# sourceMappingURL=ProgressGauge.tsx.map

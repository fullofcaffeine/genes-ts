import type {JSX} from "react"
import {Register} from "../../../genes/Register"

export type StatusBannerProps = {
	message: string,
	onDismiss?: ((() => void)) | null,
	onRetry?: ((() => void)) | null,
	tone: 'error' | 'success'
}

export function StatusBanner(props: StatusBannerProps): JSX.Element {
	const isError: boolean = props.tone == "error";
	const roleName: string = (isError) ? "alert" : "status";
	const onRetry: ((() => void)) | null = (props.onRetry ?? null);
	const onDismiss: ((() => void)) | null = (props.onDismiss ?? null);
	const retryButton: JSX.Element | null | null = (onRetry != null) ? <button type="button" className="ledger-banner-btn" onClick={function () {
		onRetry();
	}}> Retry </button> : null;
	const dismissButton: JSX.Element | null | null = (onDismiss != null) ? <button type="button" className="ledger-banner-btn" onClick={function () {
		onDismiss();
	}}> Dismiss </button> : null;
	let actions: JSX.Element | null | null;
	if (onRetry != null || onDismiss != null) {
		const actions1: JSX.Element = <>{retryButton}{dismissButton}</>;
		actions = <div className="ledger-banner-actions">{actions1}</div>;
	} else {
		actions = null;
	};
	return <div className="ledger-banner" data-tone={props.tone} role={roleName} aria-live={(isError) ? "assertive" : "polite"}><span>{props.message}</span>{actions}</div>;
}
//# sourceMappingURL=StatusBanner.tsx.map

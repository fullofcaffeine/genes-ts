import type {JSX} from "react"
import * as React__genes_jsx from "react"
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
	const retryButton: JSX.Element | null | null = (onRetry != null) ? React__genes_jsx.createElement("button", ({type: "button", className: "ledger-banner-btn", onClick: function () {
		onRetry();
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Retry ") : null;
	const dismissButton: JSX.Element | null | null = (onDismiss != null) ? React__genes_jsx.createElement("button", ({type: "button", className: "ledger-banner-btn", onClick: function () {
		onDismiss();
	}} satisfies (React__genes_jsx.ComponentPropsWithRef<"button"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), " Dismiss ") : null;
	let actions: JSX.Element | null | null;
	if (onRetry != null || onDismiss != null) {
		const actions1: JSX.Element = React__genes_jsx.createElement(React__genes_jsx.Fragment, null, retryButton, dismissButton);
		actions = React__genes_jsx.createElement("div", ({className: "ledger-banner-actions"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), actions1);
	} else {
		actions = null;
	};
	return React__genes_jsx.createElement("div", ({className: "ledger-banner", "data-tone": props.tone, role: roleName, "aria-live": (isError) ? "assertive" : "polite"} satisfies (React__genes_jsx.ComponentPropsWithRef<"div"> & React__genes_jsx.Attributes & { [K in `data-${string}`]?: string | number | boolean | null | undefined } & { [K in `aria-${string}`]?: string | number | boolean | null | undefined })), React__genes_jsx.createElement("span", null, props.message), actions);
}

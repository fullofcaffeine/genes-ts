package todo.web.components;

import genes.react.Element;
import genes.react.JSX.*;

@:ts.type("'error' | 'success'")
enum abstract BannerTone(String) to String {
  var Error = "error";
  var Success = "success";
}

typedef StatusBannerProps = {
  final message: String;
  final tone: BannerTone;
  @:optional final onRetry: Void->Void;
  @:optional final onDismiss: Void->Void;
}

@:genes.reactComponent
function StatusBanner(props: StatusBannerProps): Element {
  final isError = props.tone == BannerTone.Error;
  final roleName = isError ? "alert" : "status";
  final onRetry = props.onRetry;
  final onDismiss = props.onDismiss;

  final retryButton = onRetry != null ? <button type="button"
    className="ledger-banner-btn" onClick={() -> onRetry()}>
    Retry
  </button> : null;
  final dismissButton = onDismiss != null ? <button type="button"
    className="ledger-banner-btn" onClick={() -> onDismiss()}>
    Dismiss
  </button> : null;

  final actions = onRetry != null
    || onDismiss != null ? <div
    className="ledger-banner-actions">
    {jsx('<>{retryButton}{dismissButton}</>')}
  </div> : null;

  return <div className="ledger-banner" data-tone={props.tone} role={roleName}
    aria-live={isError ? "assertive" : "polite"}>
    <span>{props.message}</span>
    {actions}
  </div>;
}

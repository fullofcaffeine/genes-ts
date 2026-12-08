package todo.web.components;

import genes.react.Element;
import genes.react.JSX.*;

@:ts.type("'neutral' | 'open' | 'completed' | 'danger'")
enum abstract BadgeTone(String) to String {
  var Neutral = "neutral";
  var Open = "open";
  var Completed = "completed";
  var Danger = "danger";
}

typedef LedgerBadgeProps = {
  final label: String;
  @:optional final tone: BadgeTone;
}

@:genes.reactComponent
function LedgerBadge(props: LedgerBadgeProps): Element {
  final tone: BadgeTone = props.tone != null ? props.tone : BadgeTone.Neutral;
  return <span className="ledger-badge" data-tone={tone}>
    {props.label}
  </span>;
}

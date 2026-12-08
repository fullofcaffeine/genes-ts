package todo.web.components;

import genes.react.Element;
import genes.react.JSX.*;

typedef ProgressGaugeProps = {
  final completed: Int;
  final total: Int;
}

@:genes.reactComponent
function ProgressGauge(props: ProgressGaugeProps): Element {
  final radius = 17.0;
  final circumference = 2.0 * Math.PI * radius;
  final ratio = props.total == 0 ? 0.0 : props.completed / props.total;
  final percent = Math.round(ratio * 100.0);
  final dashOffset = circumference * (1.0 - ratio);

  return
    <div className="ledger-progress-card" aria-label="Task completion progress">
    <svg className="ledger-progress-ring" viewBox="0 0 44 44" aria-hidden={true}>
      <circle
        cx={22}
        cy={22}
        r={17}
        fill="none"
        stroke="#ddd2be"
        strokeWidth={4}
      />
      <circle
        cx={22}
        cy={22}
        r={17}
        fill="none"
        stroke="#235843"
        strokeWidth={4}
        strokeDasharray={circumference}
        strokeDashoffset={dashOffset}
        transform="rotate(-90 22 22)"
      />
    </svg>
    <div className="ledger-progress-figures">
      <span className="ledger-progress-percent" data-testid="progress-percent">
        {'$percent%'}
      </span>
      <span className="ledger-progress-caption">
        {'${props.completed} of ${props.total} done'}
      </span>
    </div>
  </div>;
}

import { createElement } from "react";

/** The runtime of the extern component class `Gauge` in `Gauge.hx`. */
export function Gauge(props) {
  return createElement("meter", { "data-source": "class", value: props.level });
}

import { createElement, type ReactElement } from "react";

/** The runtime of the extern component class `Gauge` in `Gauge.hx`. */
export function Gauge(props: { readonly level: number }): ReactElement {
  return createElement("meter", { "data-source": "class", value: props.level });
}

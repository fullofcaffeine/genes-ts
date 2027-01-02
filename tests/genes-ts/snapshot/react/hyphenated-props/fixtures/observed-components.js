import { Component, createElement, forwardRef, memo } from "react";

/** Reports each prop, except functions and children, as `name=value:type`. */
export function describe(props) {
  return Object.entries(props)
    .filter(([name, value]) => name !== "children" && typeof value !== "function")
    .map(([name, value]) => `${name}=${String(value)}:${typeof value}`)
    .join("|");
}

/** The runtime of the `ComponentType<PlainProps>` import. */
export function Wrapped(props) {
  return createElement("p", null, describe(props));
}

/** The runtime of the extern component class `ClassCard`. */
export class ClassCard extends Component {
  render() {
    return createElement("p", null, describe(this.props));
  }
}

/** The runtime of the `Memoized` import. */
export const Memoized = memo(Wrapped);

/** The runtime of the `Forwarded` import. It also reports that a ref came. */
export const Forwarded = forwardRef((props, ref) =>
  createElement("p", { title: ref === null ? "no ref" : "ref" }, describe(props)));

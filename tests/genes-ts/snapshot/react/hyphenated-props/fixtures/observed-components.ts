import { Component, createElement, type ReactElement } from "react";

/** Reports each prop, except functions and children, as `name=value:type`. */
export function describe(props: object): string {
  return Object.entries(props)
    .filter(([name, value]) => name !== "children" && typeof value !== "function")
    .map(([name, value]) => `${name}=${String(value)}:${typeof value}`)
    .join("|");
}

interface PlainProps {
  readonly label: string;
}

/** The runtime of the `ComponentType<PlainProps>` import. */
export function Wrapped(props: PlainProps): ReactElement {
  return createElement("p", null, describe(props));
}

/** The runtime of the extern component class `ClassCard`. */
export class ClassCard extends Component<PlainProps> {
  override render(): ReactElement {
    return createElement("p", null, describe(this.props));
  }
}

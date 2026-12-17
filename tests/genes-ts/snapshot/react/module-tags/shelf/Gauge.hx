package shelf;

import genes.react.Element;

/**
 * A module-level component named like the top-level extern class `Gauge`.
 * It must not replace that class for `<Gauge>` (`Shelf.componentType`).
 */
function Gauge(props: {final level: Int;}): Element {
  return <span data-source="module-field">{props.level}</span>;
}

package other;

import genes.react.Element;

/** A component of another package with the same name as `shelf.Tally`. */
function Tally(props: {final count: Int;}): Element {
  return <i>{props.count}</i>;
}

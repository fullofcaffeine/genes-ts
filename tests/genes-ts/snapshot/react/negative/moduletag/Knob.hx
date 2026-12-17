package moduletag;

import genes.react.Element;

/**
 * A module-level component of package `moduletag`, for the cases of
 * `KnobErrors`. A tag `<Knob>` in this package names this function only when
 * Haxe finds nothing named `Knob`.
 */
function Knob(props: {final turns: Int;}): Element {
  return <span>{props.turns}</span>;
}

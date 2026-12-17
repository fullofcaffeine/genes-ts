package display_protocol;

import genes.react.Element;

/** The props of `Meter`. */
typedef MeterProps = {
  final level: Int;
}

/**
 * A module-level component that `Main` uses as `<Meter>` without an import:
 * HXX resolves the tag to this field of the current package (see
 * `genes.react.internal.HxxComponentTag`).
 */
function Meter(props: MeterProps): Element {
  return <span className="meter">{props.level}</span>;
}

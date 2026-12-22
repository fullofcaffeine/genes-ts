package shelf;

import genes.react.Element;

/** The props of `Tally`. */
typedef TallyProps = {
  final count: Int;
  @:optional final format: (count: Int) -> String;
}

/** A module-level component that other modules of `shelf` use without an import. */
function Tally(props: TallyProps): Element {
  final text = props.format == null ? Std.string(props.count) : props.format(props.count);
  return <b>{text}</b>;
}

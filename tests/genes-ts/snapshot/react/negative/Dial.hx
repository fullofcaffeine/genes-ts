import genes.react.Element;

/**
 * A module-level component in the top-level package, for the negative case
 * `hxx_negative_module_tag_ambiguous` of `Negative.hx`.
 */
function Dial(props: {final reading: Int;}): Element {
  return <span>{props.reading}</span>;
}

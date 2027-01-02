package shelf;

import genes.react.Element;

// Tags that resolve through `genes.react.internal.HxxComponentTag`. The
// first two name the module-level function `Tally` of module `shelf.Tally`,
// which this module does not import: Haxe alone reports
// `Unknown identifier : Tally` for them. The others prove that whatever
// Haxe already finds keeps its meaning: a local variable, an import
// (`Imported.hx`), and a class that is a component.

/**
 * A module-level function of the current package, with no import. The
 * callback prop gets its argument type from `TallyProps`.
 */
function packageField(): Element {
  return <span><Tally count={1} format={count -> "No. " + count} /></span>;
}

/** The same tag inside a callback in markup. */
function packageFieldInChild(label: String): Element {
  return
    <section>{[2].map(count -> <Tally key={label} count={count} />)}</section>;
}

/** A local variable named like the module field wins, as in plain Haxe. */
function local(): Element {
  final Tally = (props: {final count: Int;}) -> <u>{props.count}</u>;
  return <Tally count={3} />;
}

/** Haxe finds the top-level class `Gauge`; it is a component, so it stays. */
function componentType(): Element {
  return <Gauge level={4} />;
}

/** A local `String` variable stays supported as a dynamic intrinsic tag. */
function localDynamicTag(): Element {
  final Tag = "h2";
  return <Tag className="heading">Title</Tag>;
}

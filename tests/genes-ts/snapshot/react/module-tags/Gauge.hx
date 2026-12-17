import genes.react.Element;

/** The props of the extern component `Gauge`. */
typedef GaugeProps = {
  final level: Int;
}

/**
 * An extern component class in the top-level package.
 *
 * Package `shelf` also has a module-level function `Gauge`. Haxe's type
 * lookup finds this class for `<Gauge>` in `shelf`, because a type of a
 * parent package is visible without an import; a class that is a component
 * keeps that meaning (`shelf.Shelf.componentType`).
 */
@:jsRequire("./gauge-component.js", "Gauge")
@:genes.jsxComponentProps("Gauge.GaugeProps")
extern class Gauge {}

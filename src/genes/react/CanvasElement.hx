package genes.react;

/**
 * Haxe view of the canvas element that React gives to a ref or an event.
 *
 * An application can have its own `js.html` modules, so the tag types need a
 * name that Genes owns. A ref and a callback in HXX get Haxe's complete
 * `js.html.CanvasElement`, which has `getContext2d`.
 *
 * This extern exists only for typing. `@:ts.type` prints `HTMLCanvasElement`.
 */
@:ts.type("HTMLCanvasElement")
extern class CanvasElement extends DomElement {
  public var height: Int;
  public var width: Int;
}

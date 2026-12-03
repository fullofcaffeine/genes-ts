package genes.react;

/**
 * Haxe view of the native button element carried by React refs and events.
 *
 * Why: an application's classpath may contain generated `js.html` modules
 * that shadow Haxe's standard DOM module names. The intrinsic schema therefore
 * needs one stable library-owned identity instead of naming the standard
 * `js.html.ButtonElement` module directly.
 *
 * What: existing annotations may keep using this focused compatibility facade.
 * Inline HXX callbacks are contextually projected to Haxe's complete
 * `js.html.ButtonElement`; the checker recognizes both as the same generated
 * browser identity without making unrelated element classes interchangeable.
 *
 * How: this is a type-only extern. `@:ts.type` prints the browser's canonical
 * `HTMLButtonElement` name and creates no runtime class or conversion.
 */
@:ts.type("HTMLButtonElement")
extern class ButtonElement extends DomElement {
  public var autofocus: Bool;
  public var disabled: Bool;
  public var name: String;
  public var type: String;
  public var value: String;
  public function checkValidity(): Bool;
  public function reportValidity(): Bool;
}

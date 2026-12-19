package genes.react;

/**
 * The fingers of a `TouchEvent`, as in `event.touches[0]`.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').TouchList")
extern class TouchList implements ArrayAccess<Touch> {
  public final length: Int;
  public function item(index: Int): Null<Touch>;
}

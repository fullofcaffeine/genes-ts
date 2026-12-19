package genes.react;

/**
 * React event of a mouse wheel or a track pad.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').WheelEvent<$0>")
extern class WheelEvent<T> extends MouseEvent<T> {
  public final deltaMode: Int;
  public final deltaX: Float;
  public final deltaY: Float;
  public final deltaZ: Float;
}

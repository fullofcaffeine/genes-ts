package genes.react;

/**
 * React event of a mouse, a pen or a finger.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').PointerEvent<$0>")
extern class PointerEvent<T> extends MouseEvent<T> {
  public final height: Float;
  public final isPrimary: Bool;
  public final pointerId: Int;
  public final pointerType: String;
  public final pressure: Float;
  public final tangentialPressure: Float;
  public final tiltX: Float;
  public final tiltY: Float;
  public final twist: Float;
  public final width: Float;
}

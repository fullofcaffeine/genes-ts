package genes.react;

/**
 * One finger of a `TouchEvent`.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').Touch")
extern class Touch {
  public final clientX: Float;
  public final clientY: Float;
  public final identifier: Int;
  public final pageX: Float;
  public final pageY: Float;
  public final screenX: Float;
  public final screenY: Float;
  public final target: js.html.EventTarget;
}

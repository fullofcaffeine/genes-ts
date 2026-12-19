package genes.react;

/**
 * React event of a CSS animation.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').AnimationEvent<$0>")
extern class AnimationEvent<T> extends SyntheticEvent<T> {
  public final animationName: String;
  public final elapsedTime: Float;
  public final pseudoElement: String;
  public final target: js.html.EventTarget;
}

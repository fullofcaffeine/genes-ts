package genes.react;

/**
 * React event of a CSS transition.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').TransitionEvent<$0>")
extern class TransitionEvent<T> extends SyntheticEvent<T> {
  public final elapsedTime: Float;
  public final propertyName: String;
  public final pseudoElement: String;
  public final target: js.html.EventTarget;
}

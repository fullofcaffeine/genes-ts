package genes.react;

/**
 * React event while an input method composes text.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').CompositionEvent<$0>")
extern class CompositionEvent<T> extends SyntheticEvent<T> {
  public final data: String;
  public final target: js.html.EventTarget;
}

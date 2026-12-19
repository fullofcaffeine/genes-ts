package genes.react;

/**
 * React event of the user interface, such as a scroll.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').UIEvent<$0>")
extern class UIEvent<T> extends SyntheticEvent<T> {
  public final detail: Int;
  public final target: js.html.EventTarget;
}

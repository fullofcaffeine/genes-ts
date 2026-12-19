package genes.react;

/**
 * React event of a change that the user makes to text.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').InputEvent<$0>")
extern class InputEvent<T> extends SyntheticEvent<T> {
  /** The new text, or `null` when the user deletes text. */
  public final data: Null<String>;

  public final target: js.html.EventTarget;
}

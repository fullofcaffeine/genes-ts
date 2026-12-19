package genes.react;

/**
 * React event of a popover, a dialog or a `details` that opens or closes.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').ToggleEvent<$0>")
extern class ToggleEvent<T> extends SyntheticEvent<T> {
  public final newState: String;
  public final oldState: String;
  public final target: js.html.EventTarget;
}

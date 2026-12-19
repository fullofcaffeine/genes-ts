package genes.react;

/**
 * React event of one or more fingers.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').TouchEvent<$0>")
extern class TouchEvent<T> extends SyntheticEvent<T> {
  public final altKey: Bool;
  public final ctrlKey: Bool;
  public final metaKey: Bool;
  public final shiftKey: Bool;
  public final changedTouches: js.html.TouchList;
  public final targetTouches: js.html.TouchList;
  public final touches: js.html.TouchList;
}

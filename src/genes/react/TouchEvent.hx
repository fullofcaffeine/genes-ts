package genes.react;

/**
 * React event of one or more fingers.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').TouchEvent<$0>")
extern class TouchEvent<T> extends UIEvent<T> {
  public final altKey: Bool;
  public final ctrlKey: Bool;
  public final metaKey: Bool;
  public final shiftKey: Bool;
  public final changedTouches: TouchList;
  public final targetTouches: TouchList;
  public final touches: TouchList;
  public function getModifierState(key: ModifierKey): Bool;
}

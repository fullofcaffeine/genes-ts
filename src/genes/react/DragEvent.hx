package genes.react;

/**
 * React event of a drag or a drop.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').DragEvent<$0>")
extern class DragEvent<T> extends MouseEvent<T> {
  public final dataTransfer: js.html.DataTransfer;
}

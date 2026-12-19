package genes.react;

/**
 * React event of a copy, cut or paste.
 *
 * This extern exists only for typing. `@:ts.type` prints React's own type.
 */
@:ts.type("import('react').ClipboardEvent<$0>")
extern class ClipboardEvent<T> extends SyntheticEvent<T> {
  public final clipboardData: js.html.DataTransfer;
  public final target: js.html.EventTarget;
}

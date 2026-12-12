package display_protocol;

/**
 * A module without inline markup. On a compilation server, editor requests
 * in this file must keep Haxe's fast path: Genes invalidates only files
 * whose classes held markup (see `InlineMarkup`).
 */
class Plain {
  public static function twice(plainArg: Int): Int {
    return plainArg * 2;
  }
}

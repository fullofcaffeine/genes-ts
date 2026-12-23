package inc;

/**
 * Extern class with two inline methods (genes-f8vc.21).
 *
 * When each inline method is first used as a value in a separate warm
 * compiler-server request, Haxe's `wrap_extern` prepends each new static to
 * the cached `inc._FableTwo.FableTwo_Impl_` wrapper class in reverse request
 * order. Genes must emit the wrapper statics in deterministic source order so
 * warm and cold builds match byte for byte.
 */
extern class FableTwo {
  public static inline function one(value: Int): Int {
    return value + 1;
  }

  public static inline function two(value: Int): Int {
    return value + 2;
  }
}

package inc;

/**
 * An enum alone in its own module (genes-rhz0). `inc.ExcludeMacro` makes it
 * extern with `exclude()` before Genes's after-typing passes, with no new
 * stamp and no metadata change.
 */
@:keep
enum ExclAlone {
  AloneOne;
  AloneTwo(n: Int);
}

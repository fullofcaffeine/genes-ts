package inc;

/**
 * An enum alone in its own module excluded after Genes's after-typing passes
 * (genes-rhz0), so `GenerationChangeSet.compareMetadata` never sees the
 * change and only the post-DCE fingerprint (`ModuleFingerprint.of` /
 * `unlisted`) can catch it before the walk.
 */
@:keep
enum ExclAloneLate {
  AloneLateOne;
  AloneLateTwo(n: Int);
}

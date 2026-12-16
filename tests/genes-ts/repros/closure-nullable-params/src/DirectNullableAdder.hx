/**
 * Direct module function exercising Register retention and lexical-binding
 * planning for nullable numeric arithmetic inside an owner-omitted module.
 */
@:genes.moduleFunction("moduleAddNullable")
function moduleAddNullable(?a: Int, b: Int): Int {
  final step = (?x: Int, y: Int) -> x + y;
  return step(a, b);
}

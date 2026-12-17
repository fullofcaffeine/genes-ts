package importlocal;

/**
 * Locals with the name of a same-module direct function.
 *
 * Why: `direct` is emitted as the module binding `direct`, and each function
 * below calls it by that name. A local with the same name hides the binding
 * in its block and in every closure inside it. Haxe resolves each call before
 * the local is declared, so Haxe sees no conflict.
 *
 * What/How: `directSuffix` calls `direct` itself, then declares a local
 * `direct` (renamed) and an authored local `direct_1`. In `closureOnly` and
 * `closureLocal` only a closure calls `direct`: the local must move, or the
 * call reaches a string and throws a TypeError. `directAndClosure` calls
 * `direct` both ways, and `DirectValue` has the closure case for a module
 * value. `noRead` and `siblingLocal` are negative controls: no closure inside
 * the local's function calls `direct`, so the local keeps its Haxe name.
 */
@:genes.moduleFunction("direct")
function direct(): String {
  return "D";
}

function directSuffix(early: Bool): String {
  if (early)
    return direct();
  final direct = "local";
  final direct_1 = "x";
  return direct + direct_1;
}

/** Only a closure calls `direct`, and the outer local `direct` encloses it. */
function closureOnly(): String {
  final inner = () -> direct();
  final direct = "outer:";
  return direct + inner();
}

/** A closure declares `direct`, and a closure inside it calls `direct`. */
function closureLocal(): String {
  final outer = () -> {
    final inner = () -> direct();
    final direct = "closure:";
    return direct + inner();
  };
  return outer();
}

/** The function calls `direct` itself and from a closure. */
function directAndClosure(early: Bool): String {
  if (early)
    return direct();
  final inner = () -> direct();
  final direct = "both:";
  return direct + inner();
}

/** Negative control: nothing calls `direct` in this function. */
function noRead(): String {
  final direct = "plain";
  return direct;
}

/** Negative control: the closure's local cannot see the outer call. */
function siblingLocal(): String {
  final inner = () -> {
    final direct = "inner";
    return direct;
  };
  return direct() + inner();
}

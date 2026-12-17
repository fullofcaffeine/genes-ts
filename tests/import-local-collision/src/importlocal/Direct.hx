package importlocal;

/**
 * Control for the existing same-module rule (`reserveDirectBindings`).
 *
 * Why: a local with the name of a same-module direct function is renamed by
 * the same suffix allocation as a local that hides an import. The renamed
 * local must not take the name of another local of the function.
 *
 * What/How: `direct` is emitted as the module binding `direct`. The function
 * below reads it, then declares a local `direct` (renamed) and an authored
 * local `direct_1`.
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

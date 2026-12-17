package importlocal;

/**
 * A local with the name of a same-module direct value.
 *
 * Why: `greeting` is emitted as the module binding `greeting`. Only the
 * closure in `valueClosureOnly` reads it, after the outer local `greeting`
 * has its value. If the local kept its name, the closure would return the
 * local's value, without an error.
 *
 * What/How: a direct module value can share its module only with other
 * direct bindings, so this case has its own module.
 */
@:genes.moduleValue("greeting")
final greeting = "G";

@:genes.moduleFunction("valueClosureOnly")
function valueClosureOnly(): String {
  final inner = () -> greeting;
  final greeting = "value:";
  return greeting + inner();
}

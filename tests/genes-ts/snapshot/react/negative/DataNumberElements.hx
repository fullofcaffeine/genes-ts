/**
 * A second provider that gives `data-` a narrower type than React's provider,
 * and declares no `aria-` prefix.
 *
 * Why: a component tag belongs to no provider. With two providers, a `data-*`
 * value on a component must fit both types. With this provider alone, no type
 * exists for `aria-*`, so a component must declare such a name.
 */
extern class DataNumberElements {
  @:genes.jsxAttributePrefix("data-")
  public static var dataAttribute: Int;

  /** This prefix is for intrinsic tags only, because of its name. */
  @:genes.jsxAttributePrefix("qa-")
  public static var qaAttribute: String;
}

package enumtag.shared;

import enumtag.Link;
import genes.react.Element;

/**
 * Even when a module explicitly imports `enumtag.Link`, a folder `import.hx`
 * importing `enumtag.Button` brings `ButtonVariant.Link = "link"` into scope.
 * HXX must fail with `GTS-HXX-TAG-007` at `<Link>` instead of emitting `<link>`.
 */
class SharedImportView {
  public static function render(): Element {
    return <Link href="/x">Go</Link>;
  }
}

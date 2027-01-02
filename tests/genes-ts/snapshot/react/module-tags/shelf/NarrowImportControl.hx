package shelf;

import genes.react.Element;
import shelf.Tally;
import shelf.Button.Button;

/**
 * Positive control for `GTS-HXX-TAG-007` (genes-562s.13): importing only the
 * needed type (`shelf.Button.Button`) instead of the whole module keeps
 * `ButtonVariant.Tally` out of scope so `<Tally>` resolves to the component.
 */
function narrowImportOverEnum(): Element {
  final format = (count: Int) -> Button.label() + ":" + count;
  return <Tally count={8} format={format} />;
}

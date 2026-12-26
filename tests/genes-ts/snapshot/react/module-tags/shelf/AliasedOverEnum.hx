package shelf;

import genes.react.Element;
import shelf.Tally.Tally as TallyComponent;
import shelf.Button;

/**
 * Positive control for `GTS-HXX-TAG-007` (genes-562s.13): importing the
 * component under an alias avoids shadowing by `ButtonVariant.Tally`.
 */
function aliasedOverEnum(): Element {
  final _variant: ButtonVariant = Tally;
  return <TallyComponent count={7} />;
}

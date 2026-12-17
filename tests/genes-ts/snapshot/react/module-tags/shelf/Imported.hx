package shelf;

import genes.react.Element;
import other.Tally;

/** An import wins over the module field of the current package. */
function imported(): Element {
  return <Tally count={6} />;
}

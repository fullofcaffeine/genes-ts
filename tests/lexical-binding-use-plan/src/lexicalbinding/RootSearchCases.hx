package lexicalbinding;

import lexicalbinding.DirectTarget.setStateValue;

/**
 * One binding read in 33 closures, and again in their function after
 * them, so the reads are not in scope order. The structural count shows that
 * one lookup does not visit every read.
 */
function retainRootSearchCases(): Array<Void->String> {
  final reads = [
    () -> setStateValue, () -> setStateValue, () -> setStateValue,
    () -> setStateValue, () -> setStateValue, () -> setStateValue,
    () -> setStateValue, () -> setStateValue, () -> setStateValue,
    () -> setStateValue, () -> setStateValue, () -> setStateValue,
    () -> setStateValue, () -> setStateValue, () -> setStateValue,
    () -> setStateValue, () -> setStateValue, () -> setStateValue,
    () -> setStateValue, () -> setStateValue, () -> setStateValue,
    () -> setStateValue, () -> setStateValue, () -> setStateValue,
    () -> setStateValue, () -> setStateValue, () -> setStateValue,
    () -> setStateValue, () -> setStateValue, () -> setStateValue,
    () -> setStateValue, () -> setStateValue
  ];
  reads.push(() -> reads[0]() + setStateValue);
  trace(setStateValue);
  return reads;
}

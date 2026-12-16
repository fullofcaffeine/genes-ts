package react_hooks;

import genes.react.State;
import react_hooks.CallableStateReplacement;

/**
 * Standalone helper module with no projected `useState` locals and no
 * signature or local annotation naming `LabelFormatter`.
 *
 * Proves two things about whole-`State` callable replacement:
 * 1. Explicit type arguments on `StateRuntime.replaceCallable<T>(state[1], ...)`
 *    do not depend on the module containing any projected dispatcher.
 * 2. Even when `LabelFormatter` never appears in any local, parameter, or
 *    return annotation in this module, dependency planning still imports
 *    `LabelFormatter` before emitting `replaceCallable<LabelFormatter | null>`.
 */
function replaceStoredHolder(holder: OptionalFormatterHolder): Void {
  holder.state.set(CallableStateReplacement.makeDefaultFormatter());
}

function replaceGenericNullable<Value>(state: State<Null<Value>>,
    next: Value): Void {
  state.set(next);
}

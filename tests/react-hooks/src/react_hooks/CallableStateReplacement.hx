package react_hooks;

import genes.react.Element;
import genes.react.React.useState;
import genes.react.React.useStateLazy;
import genes.react.State;

/**
 * A function stored as React state.
 *
 * Its parameter and result share one type, so TypeScript can mistake it for
 * React's `(previous) => next` updater form unless the generated replacement
 * call states the stored type explicitly.
 */
typedef LabelFormatter = String->String;

typedef FormatterModel = {
  final format: LabelFormatter;
  final replace: LabelFormatter->Void;
}

typedef OptionalFormatterHolder = {
  final state: State<Null<LabelFormatter>>;
}

function makeDefaultFormatter(): LabelFormatter {
  return text->text;
}

typedef FormattedLabelProps = {
  final label: String;
  final initial: LabelFormatter;
  final ?replacement: LabelFormatter;
}

/**
 * Stores a function in semantic State and replaces it through `set`.
 *
 * `set` must keep the replacement as the new value. React would otherwise call
 * a function passed to its dispatcher as an updater, with the previous
 * formatter as its argument.
 */
@:genes.reactHook
function useFormatter(initial: LabelFormatter): FormatterModel {
  final formatter = useStateLazy(() -> initial);
  return {
    format: formatter.value,
    replace: next -> formatter.set(next)
  };
}

/**
 * Replaces a nullable function value through a setter-only State.
 *
 * `Null<LabelFormatter>` has the same TypeScript inference problem as
 * `LabelFormatter`: without an explicit type argument, TypeScript still infers
 * `string` from the updater member.
 */
@:genes.reactHook
function useOptionalFormatter(initial: Null<LabelFormatter>): Null<LabelFormatter>->
  Void {
  final formatter = useStateLazy(() -> initial);
  return next -> formatter.set(next);
}

/**
 * Applies an optional replacement formatter once, during render.
 *
 * The runtime check renders this through React's server renderer, which reruns
 * the component after the render-phase update and shows the stored formatter's
 * result.
 */
@:genes.reactComponent
function FormattedLabel(props: FormattedLabelProps): Element {
  final formatter = useFormatter(props.initial);
  final applied = useState(false);
  final replacement = props.replacement;
  if (replacement != null && !applied.value) {
    applied.set(true);
    formatter.replace(replacement);
  }
  return <output>{formatter.format(props.label)}</output>;
}

/**
 * Replaces a function-valued State through a whole-tuple fallback parameter.
 */
function replaceFormatterFallback(state: State<LabelFormatter>,
    next: LabelFormatter): Void {
  state.set(next);
}

/**
 * Replaces a nullable function-valued State with a non-null function on the
 * whole-tuple `state[1]` fallback path.
 */
function replaceOptionalFormatterFallback(state: State<Null<LabelFormatter>>,
    next: LabelFormatter): Void {
  state.set(next);
}

/**
 * Clears a nullable function-valued State to `null` on the whole-tuple path.
 */
function clearOptionalFormatterFallback(state: State<Null<LabelFormatter>>): Void {
  state.set(null);
}

/**
 * Replaces a nullable function-valued State with a nullable function on the
 * whole-tuple path.
 */
function replaceOptionalFormatterMaybeFallback(state: State<Null<LabelFormatter>>,
  next: Null<LabelFormatter>): Void {
  state.set(next);
}

/**
 * Forces a local function-valued State onto the whole-tuple fallback by passing
 * it to another function, then also replaces directly on that local.
 */
@:genes.reactHook
function useFallbackFormatter(initial: LabelFormatter,
    replacement: LabelFormatter): LabelFormatter {
  final formatter = useStateLazy(() -> initial);
  replaceFormatterFallback(formatter, replacement);
  formatter.set(replacement);
  return formatter.value;
}

/**
 * Forces a local nullable function-valued State onto the whole-tuple fallback,
 * then replaces with both non-null and null values.
 */
@:genes.reactHook
function useFallbackOptionalFormatter(initial: Null<LabelFormatter>,
    replacement: LabelFormatter): Null<LabelFormatter> {
  final formatter = useStateLazy(() -> initial);
  replaceOptionalFormatterFallback(formatter, replacement);
  clearOptionalFormatterFallback(formatter);
  replaceOptionalFormatterMaybeFallback(formatter, replacement);
  CallableStateFallbackHelper.replaceStoredHolder({state: formatter});
  CallableStateFallbackHelper.replaceGenericNullable(formatter, replacement);
  formatter.set(replacement);
  formatter.set(null);
  return formatter.value;
}

/**
 * Renders a component that replaces a nullable function-valued State through
 * the whole-tuple fallback helper during render.
 */
@:genes.reactComponent
function FallbackFormattedLabel(props: FormattedLabelProps): Element {
  final formatter = useStateLazy(() -> (null : Null<LabelFormatter>));
  final applied = useState(false);
  final replacement = props.replacement;
  if (replacement != null && !applied.value) {
    applied.set(true);
    replaceOptionalFormatterFallback(formatter, replacement);
  }
  final active = formatter.value;
  return
    <output>{active == null ? props.initial(props.label) : active(props.label)}</output>;
}

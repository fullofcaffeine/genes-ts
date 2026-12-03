package react_hooks;

import genes.react.Element;
import genes.react.React.useState;
import genes.react.React.useStateLazy;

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

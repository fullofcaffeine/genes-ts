import genes.react.AnchorElement;
import genes.react.DomElement;
import genes.react.Element;
import genes.react.InputElement;
import genes.react.MouseEvent;
import genes.react.ReactRef.RefObject;
import genes.react.SyntheticEvent;
import genes.ts.Imports;
import genes.ts.Undefinable;
import genes.ts.Unknown;
// Brings the class `moduletag.Dial` into scope for the case
// `hxx_negative_module_tag_ambiguous` in `main`. The parentheses keep this
// guard apart from that case's branch, which the harness looks up by text.
#if (hxx_negative_module_tag_ambiguous)
import moduletag.*;
#end

typedef RequiredProps = {
  final label: String;
}

typedef NativeFieldProps = {
  @:native("aria-controls")
  final ariaControls: String;
}

/** A list is not a value that any `data-*` attribute accepts. */
typedef WrongDataSpreadProps = {
  final label: String;
  @:native("data-rows")
  final dataRows: Array<String>;
}

/** Without `@:ts.optional`, Haxe gives the absent field the type `Null<T>`. */
typedef OptionalDataSpreadProps = {
  @:optional
  @:native("data-id")
  final dataId: String;
}

typedef TextChildProps = {
  final children: String;
}

typedef TextChildListProps = {
  final children: Array<String>;
}

typedef ElementChildProps = {
  final children: Element;
}

/**
 * Gives the negative HXX cases an extern component with an exact child type.
 *
 * Why: a plain Haxe function already carries its property schema in its
 * argument type, but an extern component value needs an explicit link to the
 * schema that HXX should validate.
 *
 * What: `@:genes.jsxComponentProps` selects `ElementChildProps`, whose required
 * `children` field accepts exactly one `Element`.
 *
 * How: the metadata is read only while HXX checks these compile-failure
 * fixtures. It adds no runtime constructor, import, or JavaScript behavior.
 */
@:genes.jsxComponentProps("Negative.ElementChildProps")
extern class ExactElementComponent {}

/**
 * Models a spread whose `children` field may be absent at runtime.
 *
 * `@:optional` tells Haxe the object can omit the field, which is the exact
 * fact this diagnostic exercises. `@:ts.optional` is deliberately absent:
 * that separate metadata changes null/undefined output for a supplied value,
 * not the property's runtime presence.
 */
typedef OptionalTextChildSpreadProps = {
  @:optional
  var children: String;
}

typedef MaybeRequiredProps = {
  @:optional var label: String;
}

typedef NotReactNode = {
  final label: String;
}

typedef AbstractSpreadFields = {
  final label: String;
}

@:forward
abstract AbstractSpreadProps(AbstractSpreadFields) from AbstractSpreadFields {}

typedef WrongAbstractSpreadFields = {
  final label: Int;
}

@:forward
abstract WrongAbstractSpreadProps(WrongAbstractSpreadFields)
  from WrongAbstractSpreadFields {}

/** Nominal string-backed value whose constructors are the only valid tones. */
enum abstract ButtonTone(String) {
  final Primary = "primary";
}

typedef StyledProps = {
  @:optional final style: genes.react.CSSProperties;
  @:optional final details: {@:optional final inner: {@:optional final id: String;};};
  @:optional final rows: Array<{@:optional final id: String;}>;
  @:optional final meta: {@:optional @:native("data-id") final dataId: String;};
}

typedef ToneProps = {
  final tone: ButtonTone;
}

/** Scalar abstract used to prove a shared String runtime is not an object. */
abstract ScalarLabel(String) from String {}

typedef OptionalCallbackProps = {
  final onValue: (?value: String) -> Void;
}

typedef RequiredCallbackProps = {
  final onValue: String->Void;
}

extern class FirstEventTarget {}
extern class SecondEventTarget {}

/** Same visible method as FormData, but no explicit shared host identity. */
extern class StructuralFormData {
  function has(name: String): Bool;
}

/** Explicitly points at a different native global and must stay incompatible. */
@:native("URLSearchParams")
extern class WrongHostFormData {
  function has(name: String): Bool;
}

typedef EventProps = {
  final onClick: MouseEvent<FirstEventTarget>->Void;
}

typedef StringListProps = {
  final values: Array<String>;
}

typedef WeakSchemaProps = {
  // Deliberately invalid: component contracts must never hide weak values.
  final value: Dynamic;
}

typedef NullableProps = {
  final label: Null<String>;
}

typedef OptionalNullableProps = {
  @:optional var label: Null<String>;
}

typedef RequiredUndefinableProps = {
  final value: Undefinable<String>;
}

typedef RecursiveItem = {
  final label: String;
  final children: Null<Array<RecursiveItem>>;
}

typedef RecursiveItemsProps = {
  final items: Array<RecursiveItem>;
}

typedef RecursiveUnsafeItem = {
  final children: Null<Array<RecursiveUnsafeItem>>;
  // Deliberately weak: the negative fixture proves recursion cannot hide it.
  final payload: Dynamic;
}

typedef RecursiveUnsafeItemsProps = {
  final items: Array<RecursiveUnsafeItem>;
}

extern interface InheritedRequiredProps {
  var label: String;
}

extern interface InheritedExtraProps extends InheritedRequiredProps {
  var tone: String;
}

/**
 * One-source negative fixture selected by an `hxx_negative_*` build define.
 *
 * Each branch contains exactly one invalid HXX expression. The harness checks
 * its stable diagnostic and exact authored line before any TypeScript runs.
 */
class Negative {
  // An instance field for the case `hxx_negative_module_tag_top_level` in
  // `main`. The parentheses keep this guard apart from that case's branch.
  #if (hxx_negative_module_tag_top_level)
  function Dial(props: {final reading: Int;}): Element {
    return <span>{props.reading}</span>;
  }
  #end

  static function Button(props: RequiredProps): Element {
    return <button>{props.label}</button>;
  }

  static function NativeField(props: NativeFieldProps): Element {
    return <span>{props.ariaControls}</span>;
  }

  static function Styled(props: StyledProps): Element {
    return <span style={props.style ?? {}}>styled</span>;
  }

  static function ToneButton(props: ToneProps): Element {
    return <button>{props.tone}</button>;
  }

  static function TextChild(props: TextChildProps): Element {
    return <span>{props.children}</span>;
  }

  static function TextChildList(props: TextChildListProps): Element {
    return <span>{props.children}</span>;
  }

  static function BadReturn(): NotReactNode {
    return {label: "not an element"};
  }

  static function AsyncComponent(): js.lib.Promise<Element> {
    return js.lib.Promise.resolve(<span>Async component</span>);
  }

  static function BadAsyncReturn(): js.lib.Promise<NotReactNode> {
    return js.lib.Promise.resolve({label: "not an element"});
  }

  static function OptionalCallback(props: OptionalCallbackProps): Element {
    return <span>optional callback</span>;
  }

  static function RequiredCallback(props: RequiredCallbackProps): Element {
    return <span>required callback</span>;
  }

  static function EventButton(props: EventProps): Element {
    return <button>event</button>;
  }

  static function StringList(props: StringListProps): Element {
    return <span>{props.values.join(",")}</span>;
  }

  static function WeakSchema(props: WeakSchemaProps): Element {
    return <span>weak schema</span>;
  }

  static function NullableLabel(props: NullableProps): Element {
    return <span>{props.label}</span>;
  }

  static function OptionalNullableLabel(props: OptionalNullableProps): Element {
    return <span>{props.label}</span>;
  }

  static function RequiredUndefinable(props: RequiredUndefinableProps): Element {
    return <span>{props.value}</span>;
  }

  static function RecursiveItems(props: RecursiveItemsProps): Element {
    return <span>{props.items.length}</span>;
  }

  static function RecursiveUnsafeItems(props: RecursiveUnsafeItemsProps): Element {
    return <span>{props.items.length}</span>;
  }

  static function InheritedCard(props: InheritedExtraProps): Element {
    return <aside>{props.label}</aside>;
  }

  static function requiresValue(value: String): Void {}

  static function acceptsOptionalTail(value: String, ?debug: Bool): Void {}

  static function wrongEventTarget(event: MouseEvent<SecondEventTarget>): Void {}

  static function wrongGeneralEventTarget(event: SyntheticEvent<SecondEventTarget>): Void {}

  static function wrongAnchorEventTarget(event: MouseEvent<InputElement>): Void {}

  static function wrongDialogEventTarget(event: SyntheticEvent<InputElement>): Void {}

  static function wrongInputRefTarget(element: Null<genes.react.AnchorElement>): Void {}

  static function wrongInputRefResult(element: Null<InputElement>): String {
    return "not-a-cleanup";
  }

  static function wrongSvgRefTarget(element: Null<DomElement>): Void {}

  static function wrongButtonRefTarget(element: Null<InputElement>): Void {}

  static function wrongFormActionParameter(value: Int): Void {}

  static function tooManyFormActionArguments(data: js.html.FormData,
    required: String): Void {}

  static function wrongAsyncFormActionResult(data: js.html.FormData): js.lib.Promise<String> {
    return js.lib.Promise.resolve("not void");
  }

  static function structuralFormAction(data: StructuralFormData): Void {}

  static function wrongHostFormAction(data: WrongHostFormData): Void {}

  static function maybeRequiredProps(): MaybeRequiredProps {
    return {};
  }

  /**
   * Models an async boundary whose result React deliberately ignores.
   *
   * `Unknown` stays inside the returned promise and never becomes the event
   * property's value. The positive branch below proves HXX checks the callback
   * arguments while respecting the expected `Void` result contract.
   */
  static function ignoredAsyncResult(): js.lib.Promise<Unknown> {
    return js.lib.Promise.resolve(Unknown.fromBoundary("ignored result"));
  }

  static function main(): Void {
    #if hxx_negative_unknown_intrinsic
    final value = <dvi />;
    #elseif hxx_negative_unknown_custom_intrinsic
    final value = <x-widget />;
    #elseif hxx_negative_intrinsic_prop
    final value = <div href="/wrong" />;
    #elseif hxx_negative_intrinsic_prop_type
    final value = <button disabled="yes" />;
    #elseif hxx_negative_style_misspelled
    final value = <div style={{boxShadw: "none"}} />;
    #elseif hxx_negative_style_number_for_text
    final value = <div style={{boxShadow: 1}} />;
    #elseif hxx_negative_style_custom_property
    final value = <div style={{"--accent": "red"}} />;
    #elseif hxx_negative_style_component_custom_property
    final value = <Styled style={{"--accent": "red"}} />;
    #elseif hxx_negative_nested_undeclared_name
    final value = <Styled details={{inner: {"x-y": "1"}}} />;
    #elseif hxx_negative_undeclared_name_in_list
    final value = <Styled rows={[{id: "a"}, {"x-y": "1"}]} />;
    #elseif hxx_negative_undeclared_name_in_branch
    final on = Math.random() > 0.5;
    final value = <div style={on ? {top: 1} : {"--accent": "red"}} />;
    #elseif hxx_negative_native_field_name
    final value = <Styled meta={{dataId: "1"}} />;
    #elseif hxx_negative_details_open_type
    final value = <details open="yes">Invalid details</details>;
    #elseif hxx_negative_div_open
    final value = <div open={true}>Invalid div</div>;
    #elseif hxx_negative_dialog_open_type
    final value = <dialog open="yes">Invalid dialog</dialog>;
    #elseif hxx_negative_dialog_event_target
    final value = <dialog onCancel={wrongDialogEventTarget}>Invalid target</dialog>;
    #elseif hxx_negative_ref_value
    final value = <input ref="not-a-ref" />;
    #elseif hxx_negative_ref_target
    final value = <input ref={wrongInputRefTarget} />;
    #elseif hxx_negative_ref_result
    final value = <input ref={wrongInputRefResult} />;
    #elseif hxx_negative_ref_object_target
    // Build a real typed React ref object without a cast. The test should fail
    // because an anchor object cannot be attached to an input element.
    final createRef: Void->
      RefObject<AnchorElement> = Imports.namedImport("react", "createRef");
    final anchorRef = createRef();
    final value = <input ref={anchorRef} />;
    #elseif hxx_negative_svg_ref_target
    final value = <svg ref={wrongSvgRefTarget} />;
    #elseif hxx_negative_button_ref_target
    final value = <button ref={wrongButtonRefTarget}>Wrong ref</button>;
    #elseif hxx_negative_button_ref_object_target
    final createRef: Void->
      RefObject<InputElement> = Imports.namedImport("react", "createRef");
    final inputRef = createRef();
    final value = <button ref={inputRef}>Wrong object ref</button>;
    #elseif hxx_negative_button_ref_member
    final value = <button ref={element -> {
      if (element != null)
        element.select();
    }}>Invalid member</button>;
    #elseif hxx_negative_button_autofocus_type
    final value = <button autoFocus="yes">Invalid autofocus</button>;
    #elseif hxx_negative_svg_autofocus
    final value = <svg autoFocus />;
    #elseif hxx_negative_svg_dash_type
    final value = <circle strokeDashoffset={false} />;
    #elseif hxx_negative_intrinsic_null
    // React's `href?: string | undefined` accepts omission or an explicit
    // JavaScript undefined value. Haxe null is a different supplied value and
    // strict TypeScript rejects it, so HXX must reject it first too.
    final value = <a href={null}>Invalid null href</a>;
    #elseif hxx_negative_handler
    final value = <button onClick="not-a-handler" />;
    #elseif hxx_negative_form_action_parameter
    final value = <form action={wrongFormActionParameter}></form>;
    #elseif hxx_negative_form_action_arity
    final value = <form action={tooManyFormActionArguments}></form>;
    #elseif hxx_negative_form_action_result
    final value = <form action={wrongAsyncFormActionResult}></form>;
    #elseif hxx_negative_form_action_structural_facade
    // Matching methods do not prove that two externs name one host object.
    final value = <button formAction={structuralFormAction}>Save</button>;
    #elseif hxx_negative_form_action_wrong_host
    // A different explicit native identity must not match FormData.
    final value = <input type="submit" formAction={wrongHostFormAction} />;
    #elseif hxx_negative_component_missing
    final value = <Button />;
    #elseif hxx_negative_component_extra
    final value = <Button label="Save" extra="wrong" />;
    #elseif hxx_negative_component_wrong
    final value = <Button label={123} />;
    #elseif hxx_negative_component_duplicate
    final value = <Button label="Save" label="Again" />;
    #elseif hxx_negative_native_component_wrong
    final value = <NativeField aria-controls={42} />;
    #elseif hxx_negative_hyphenated_value
    final wrong = {text: "not a string, number or Boolean"};
    final value = <Button label="Save" aria-label={wrong} />;
    #elseif hxx_negative_hyphenated_null
    // The same rule as for `<button aria-label={null}>`.
    final value = <Button label="Save" aria-label={null} />;
    #elseif hxx_negative_hyphenated_nullable
    final maybe: Null<String> = null;
    final value = <Button label="Save" aria-label={maybe} />;
    #elseif hxx_negative_hyphenated_optional_spread
    final props: OptionalDataSpreadProps = {};
    final value = <Button label="Save" {...props} />;
    #elseif hxx_negative_hyphenated_callback
    final value = <Button label="Save" data-run={requiresValue} />;
    #elseif hxx_negative_hyphenated_other_family
    final value = <Button label="Save" x-label="wrong" />;
    #elseif hxx_negative_hyphenated_camel_case
    final value = <Button label="Save" ariaLabel="wrong" />;
    #elseif hxx_negative_hyphenated_twice
    final value = <Button label="Save" data-id="1" data-id="2" />;
    #elseif hxx_negative_hyphenated_declared_twice
    final props: NativeFieldProps = {ariaControls: "again"};
    final value = <NativeField aria-controls="panel" {...props} />;
    #elseif hxx_negative_hyphenated_declared_missing
    final value = <NativeField aria-label="no replacement for aria-controls" />;
    #elseif hxx_negative_hyphenated_spread
    final props: WrongDataSpreadProps = {label: "Save", dataRows: ["1"]};
    final value = <Button {...props} />;
    #elseif hxx_negative_hyphenated_all_providers
    final value = <Button label="Save" data-count="1" />;
    #elseif hxx_positive_hyphenated_all_providers
    final value = <Button label="Save" data-count={1} aria-label="one" />;
    #elseif hxx_negative_hyphenated_no_contract
    // This component is extern, so the fixture has no intrinsic tag here. The
    // provider of this case declares none.
    final value = <ExactElementComponent aria-label="untyped" />;
    #elseif hxx_negative_hyphenated_provider_prefix
    final value = <Button label="Save" qa-id="1" />;
    #elseif hxx_negative_unexpected_child
    final value = <Button label="Save">wrong</Button>;
    #elseif hxx_negative_wrong_child
    final value = <TextChild><span>wrong</span></TextChild>;
    #elseif hxx_negative_missing_child
    final value = <TextChild />;
    #elseif hxx_negative_element_text_child
    final value = <ExactElementComponent>text is not an element</ExactElementComponent>;
    #elseif hxx_negative_element_multiple_children
    final value = <ExactElementComponent><span>one</span><strong>two</strong></ExactElementComponent>;
    #elseif hxx_negative_element_missing_child
    final value = <ExactElementComponent />;
    #elseif hxx_negative_element_named_text_child
    final value = <ExactElementComponent children="text is not an element" />;
    #elseif hxx_negative_element_spread_text_child
    final props = {children: "text is not an element"};
    final value = <ExactElementComponent {...props} />;
    #elseif hxx_negative_scalar_for_array_child
    final value = <TextChildList>one</TextChildList>;
    #elseif hxx_negative_unsafe_array_child
    // This intentionally weak boundary proves that using one array expression
    // for `children` still performs HXX's normal deep type-safety check.
    final unsafeChildren: Array<Dynamic> = ["unsafe"];
    final value = <TextChildList>{unsafeChildren}</TextChildList>;
    #elseif hxx_negative_named_and_nested_child
    final value = <TextChild children="one">two</TextChild>;
    #elseif hxx_negative_required_spread_and_nested_child
    final props: TextChildProps = {children: "one"};
    final value = <TextChild {...props}>two</TextChild>;
    #elseif hxx_negative_optional_spread_missing_child
    final props: OptionalTextChildSpreadProps = {};
    final value = <TextChild {...props} />;
    #elseif hxx_negative_intrinsic_child
    final invalid = {label: "not a React child"};
    final value = <div>{invalid}</div>;
    #elseif hxx_negative_spread_non_object
    final invalid = 42;
    final value = <div {...invalid} />;
    #elseif hxx_negative_spread_extra
    final invalid = {href: "/wrong"};
    final value = <div {...invalid} />;
    #elseif hxx_negative_spread_wrong
    final invalid = {label: 42};
    final value = <Button {...invalid} />;
    #elseif hxx_negative_abstract_spread_wrong
    final props: WrongAbstractSpreadProps = {label: 42};
    final value = <Button {...props} />;
    #elseif hxx_negative_abstract_spread_non_object
    final label: ScalarLabel = "not an object";
    final value = <div {...label} />;
    #elseif hxx_negative_enum_abstract_prop
    final value = <ToneButton tone="idle" />;
    #elseif hxx_negative_spread_optional_required
    final value = <Button {...maybeRequiredProps()} />;
    #elseif hxx_negative_non_component
    final NotComponent = 42;
    final value = <NotComponent />;
    #elseif hxx_negative_module_tag_ambiguous
    // Haxe finds the class `moduletag.Dial` through the wildcard import, and
    // module `Dial` of this package declares the module-level function
    // `Dial`. The class is not a component, so HXX does not guess.
    final value = <Dial reading={1} />;
    #elseif hxx_negative_module_tag_top_level
    // `main` is static, so it cannot use the instance field `Dial`. Because
    // module `Dial` exists in the top-level package, Haxe reports
    // `Module Dial does not define type Dial` here, not
    // `Unknown identifier : Dial`. That answer does not prove that nothing
    // has the name, so the tag keeps it and does not become the module
    // function `Dial`.
    final value = <Dial reading={2} />;
    #elseif hxx_negative_component_return
    final value = <BadReturn />;
    #elseif hxx_negative_async_component_return
    final value = <BadAsyncReturn />;
    #elseif hxx_negative_unsafe_key
    // This deliberately weak value exists only to prove HXX rejects an unsafe
    // boundary before anything is emitted. Successful fixtures never use it.
    final unsafeKey: Dynamic = "unsafe";
    final value = <Button label="Save" key={unsafeKey} />;
    #elseif hxx_negative_event_target
    final value = <EventButton onClick={wrongEventTarget} />;
    #elseif hxx_negative_inherited_event_target
    final value = <EventButton onClick={wrongGeneralEventTarget} />;
    #elseif hxx_negative_anchor_event_target
    // Browser compatibility is exact: an input target cannot fill an anchor
    // handler merely because both types are DOM elements.
    final value = <a onClick={wrongAnchorEventTarget}>Wrong target</a>;
    #elseif hxx_negative_optional_callback
    final value = <OptionalCallback onValue={requiresValue} />;
    #elseif hxx_negative_inherited_missing
    final value = <InheritedCard tone="warm" />;
    #elseif hxx_negative_nested_unsafe
    // This deliberately weak element type proves that a typed container does
    // not hide an unsafe value from HXX validation.
    final unsafeValues: Array<Dynamic> = ["unsafe"];
    final value = <StringList values={unsafeValues} />;
    #elseif hxx_negative_schema_unsafe
    // A concrete value cannot make a weak component declaration safe. The
    // contract itself must be precise before HXX relies on it.
    final value = <WeakSchema value="apparently safe" />;
    #elseif hxx_negative_any_value
    // Core Any is an unchecked boundary even though Haxe can unify it with a
    // concrete property type in both directions.
    final unsafeValue: Any = "unsafe";
    final value = <Button label={unsafeValue} />;
    #elseif hxx_negative_nested_any
    // A container does not make its Any element contract precise.
    final unsafeValues: Array<Any> = ["unsafe"];
    final value = <StringList values={unsafeValues} />;
    #elseif hxx_negative_nullable_prop
    // Passing a property explicitly is different from omitting it. A value
    // that may be null cannot fill a required non-null String contract.
    final nullableLabel: Null<String> = null;
    final value = <Button label={nullableLabel} />;
    #elseif hxx_negative_nullable_payload
    // A nullable contract still checks the type carried inside Null<T>.
    final nullableNumber: Null<Int> = 1;
    final value = <NullableLabel label={nullableNumber} />;
    #elseif hxx_negative_required_undefinable_missing
    // A required property stays required even when its supplied value may be
    // JavaScript undefined.
    final value = <RequiredUndefinable />;
    #elseif hxx_negative_null_to_undefinable
    // Haxe null and JavaScript undefined are separate boundary contracts.
    final nullableLabel: Null<String> = null;
    final value = <RequiredUndefinable value={nullableLabel} />;
    #elseif hxx_negative_recursive_unsafe
    // The recursive edge is valid, but it must not hide this deliberately
    // weak payload from HXX's deep property validation.
    final item: RecursiveUnsafeItem = {
      children: null,
      payload: "unsafe"
    };
    final value = <RecursiveUnsafeItems items={[item]} />;
    #elseif hxx_negative_duplicate_prefix
    final value = <x-duplicate />;
    #elseif hxx_negative_ts_optional_null
    final value = <x-ts-optional label={null}>Invalid null</x-ts-optional>;
    #elseif hxx_positive_ignored_callback_result
    // @formatter:off
    final value = <button onClick={() -> ignoredAsyncResult()} />;
    // @formatter:on
    #elseif hxx_positive_async_component_return
    // React 19 admits a Promise of a renderable node from a component. HXX
    // checks the inner node type before any TypeScript output is generated.
    final value = <AsyncComponent />;
    #elseif hxx_positive_abstract_spread
    // The abstract remains a zero-runtime typed view over one closed object.
    final props: AbstractSpreadProps = {label: "abstract spread"};
    final value = <Button {...props} />;
    #elseif hxx_positive_recursive_props
    final item: RecursiveItem = {
      label: "root",
      children: null
    };
    final value = <RecursiveItems items={[item]} />;
    #elseif hxx_positive_nullable_prop
    // Nullable values remain valid when the component contract explicitly
    // admits null; only nullable-to-required assignments are rejected.
    final nullableLabel: Null<String> = null;
    final value = <NullableLabel label={nullableLabel} />;
    #elseif hxx_positive_plain_to_nullable
    final value = <NullableLabel label="present" />;
    #elseif hxx_positive_literal_null
    final value = <NullableLabel label={null} />;
    #elseif hxx_positive_undefinable_prop
    // The key is present even though its value intentionally carries the
    // JavaScript undefined sentinel.
    final maybeValue: Undefinable<String> = Undefinable.absent();
    final value = <RequiredUndefinable value={maybeValue} />;
    #elseif hxx_positive_optional_nullable_spread
    final props: OptionalNullableProps = {label: null};
    final value = <OptionalNullableLabel {...props} />;
    #elseif hxx_positive_optional_trailing_callback
    // A callback may accept an extra optional parameter: React calls it with
    // the required prefix and the callback does not require the extra value.
    final value = <RequiredCallback onValue={acceptsOptionalTail} />;
    #elseif hxx_positive_ts_optional_undefined
    final absentLabel: Undefinable<String> = Undefinable.absent();
    final value = <x-ts-optional label={absentLabel}>Absent label</x-ts-optional>;
    #elseif hxx_positive_ts_optional_spread
    final props: TsOptionalElements.TsOptionalProps = {};
    final value = <x-ts-optional {...props} />;
    #elseif hxx_positive_shared_schema
    final first = <x-first tone="warm" />;
    final second = <x-second tone="cool" />;
    final other = <x-other count={1} />;
    final sibling = <x-sibling count={3} />;
    final text = <x-text value="label" />;
    final count = <x-count value={2} />;
    #elseif hxx_negative_shared_schema_second_tag
    final value = <x-second tone={1} />;
    #elseif hxx_negative_shared_schema_same_name
    final value = <x-other tone="warm" />;
    #elseif hxx_negative_shared_schema_same_module
    final value = <x-sibling tone="warm" />;
    #elseif hxx_negative_shared_schema_type_argument
    final value = <x-count value="label" />;
    #elseif hxx_negative_dynamic_marker_unsafe_prop
    // A runtime tag cannot select one intrinsic schema, but its marker values
    // must still cross HXX's normal deep type-safety gate before emission.
    // Dynamic is intentional only in this negative fixture: a properly typed
    // value would be safe and could not prove that compilation stops before
    // the weak value reaches generated code.
    final runtimeTag = "aside";
    final unsafeValue: Dynamic = "unsafe";
    final value = genes.react.internal.Jsx.__jsx(runtimeTag, {
      __genesJsxPropName: "data-mode",
      __genesJsxPropValue: unsafeValue,
      __genesJsxPropNext: {
        __genesJsxPropsEnd: true
      }
    }, {__genesJsxChildrenEnd: true});
    #elseif hxx_negative_fake_hxx_candidate_value
    // A value merely cast to the nominal candidate type is not the exact
    // candidate field. Actual `@:privateAccess` minting is allowed and covered
    // by the positive and shared-carrier fixtures.
    final fakeCandidate: Void->
      genes.react.internal.HxxRootCandidate = cast null;
    final value = genes.react.internal.Jsx.__hxxJsx(fakeCandidate, "div", {
      __genesJsxPropsEnd: true
    }, {__genesJsxChildrenEnd: true});
    #elseif hxx_negative_keyboard_unknown_modifier
    final value = <textarea onKeyDown={event -> trace(event.shiftPressed)}></textarea>;
    #elseif hxx_negative_keyboard_modifier_type
    final value = <textarea onKeyDown={event -> {
      final bad: String = event.shiftKey;
      trace(bad);
    }}></textarea>;
    #elseif hxx_negative_keyboard_modifier_write
    final value = <textarea onKeyDown={event -> {
      event.shiftKey = true;
    }}></textarea>;
    #end
  }
}

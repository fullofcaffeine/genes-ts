package genes.react;

import genes.ts.Undefinable;

/**
 * Typed property building blocks for the default React intrinsic provider.
 *
 * Why: Haxe must know what `<input checked>` or `<a href="...">` means before
 * any TypeScript exists. Parsing `@types/react` during every build would make
 * compiler correctness depend on a downstream package and version.
 *
 * What: these closed structures cover a practical, reviewed subset of common
 * HTML, SVG, style, event, and form properties. Missing valid ecosystem fields
 * should be added here or supplied by a custom provider, never accepted through
 * an unsafe catch-all.
 *
 * How: `@:genes.compilerInternal` keeps the schemas available through typing
 * and hides them from public output. `@:genes.semanticOnly` additionally says
 * generated code never names these aliases, so their local TypeScript
 * declarations may also be omitted. `DomPropsOf` holds properties shared by
 * HTML and SVG elements, while `HtmlPropsOf` adds HTML-only properties such as
 * `autoFocus` and carries the schema's element boundary into React events and
 * refs. Anchor, button, canvas, dialog, and input schemas use exact identities;
 * ordinary HTML and SVG schemas use their safe browser-family base. `JsxContext`
 * projects those facades to Haxe's complete standard DOM externs when typing
 * inline callbacks. Type-only reachability treats compiler-loaded aliases as
 * dependencies rather than roots, so contextual typing does not publish the
 * browser extern's unrelated support graph.
 */
@:genes.compilerInternal
@:genes.semanticOnly
typedef Key = OneOf3<String, Int, Float>;

@:genes.compilerInternal
@:genes.semanticOnly
typedef AttributeValue = OneOf4<String, Int, Float, Bool>;

@:genes.compilerInternal
@:genes.semanticOnly
typedef NumberLike = OneOf3<String, Int, Float>;

@:genes.compilerInternal
@:genes.semanticOnly
typedef FormValue = OneOf3<String, Int, Array<String>>;

/** Result React 19 permits from a native form action callback. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef FormActionResult = OneOf2<Void, js.lib.Promise<Void>>;

/**
 * Checked callback contract for React 19 form actions.
 *
 * The result union stays inside one function type to match React's
 * `(formData: FormData) => void | Promise<void>` declaration. In particular,
 * an async callback must resolve to `Void`; splitting this into separate
 * function-union arms would let the ordinary ignored-`Void` callback rule hide
 * an invalid `Promise<T>` result.
 */
@:genes.compilerInternal
@:genes.semanticOnly
typedef FormAction = js.html.FormData->FormActionResult;

/** String URL or React 19 function action accepted by form controls. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef FormActionValue = OneOf2<String, FormAction>;

/** A deliberately structural subset of React's typed style object. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef CSSProperties = {
  @:optional var color: String;
  @:optional var background: String;
  @:optional var backgroundColor: String;
  @:optional var alignItems: String;
  @:optional var border: String;
  @:optional var borderBottom: String;
  @:optional var borderColor: String;
  @:optional var borderRadius: NumberLike;
  @:optional var display: String;
  @:optional var flex: String;
  @:optional var flexDirection: String;
  @:optional var fontFamily: String;
  @:optional var fontSize: NumberLike;
  @:optional var gap: NumberLike;
  @:optional var gridTemplateColumns: String;
  @:optional var height: NumberLike;
  @:optional var justifyContent: String;
  @:optional var listStyle: String;
  @:optional var margin: NumberLike;
  @:optional var marginTop: NumberLike;
  @:optional var marginRight: NumberLike;
  @:optional var marginBottom: NumberLike;
  @:optional var marginLeft: NumberLike;
  @:optional var maxWidth: NumberLike;
  @:optional var minHeight: NumberLike;
  @:optional var opacity: Float;
  @:optional var overflow: String;
  @:optional var padding: NumberLike;
  @:optional var paddingTop: NumberLike;
  @:optional var paddingRight: NumberLike;
  @:optional var paddingBottom: NumberLike;
  @:optional var paddingLeft: NumberLike;
  @:optional var position: String;
  @:optional var textAlign: String;
  @:optional var textDecoration: String;
  @:optional var transform: String;
  @:optional var transition: String;
  @:optional var width: NumberLike;
  @:optional var zIndex: Int;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef InnerHtml = {
  final __html: String;
}

/** Properties shared by standard HTML elements. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef HtmlProps = HtmlPropsOf<DomElement>;

/**
 * Shared DOM properties common to HTML and SVG elements, with the concrete
 * event-target and ref element preserved.
 */
@:genes.compilerInternal
@:genes.semanticOnly
typedef DomPropsOf<T> = {
  @:optional var children: Node;
  @:optional var key: Key;

  /**
   * React distinguishes an omitted ref, JavaScript `undefined`, and an
   * explicitly supplied `null`. `Undefinable` protects the authored inner
   * `Null` from Haxe's optional-field wrapper so HXX can validate all three.
   */
  @:optional var ref: Undefinable<ReactRef<T>>;

  @:optional var id: String;
  @:optional var className: String;
  @:optional var title: String;
  @:optional var role: String;
  @:optional var style: CSSProperties;
  @:optional var tabIndex: Int;
  @:optional var hidden: Bool;
  @:optional var dir: String;
  @:optional var lang: String;
  @:optional var draggable: Bool;
  @:optional var contentEditable: Bool;
  @:optional var spellCheck: Bool;
  @:optional var suppressContentEditableWarning: Bool;
  @:optional var suppressHydrationWarning: Bool;
  @:optional var dangerouslySetInnerHTML: InnerHtml;
  @:optional var onClick: MouseEvent<T>->Void;
  @:optional var onDoubleClick: MouseEvent<T>->Void;
  @:optional var onMouseDown: MouseEvent<T>->Void;
  @:optional var onMouseUp: MouseEvent<T>->Void;
  @:optional var onMouseEnter: MouseEvent<T>->Void;
  @:optional var onMouseLeave: MouseEvent<T>->Void;
  @:optional var onMouseMove: MouseEvent<T>->Void;
  @:optional var onKeyDown: KeyboardEvent<T>->Void;
  @:optional var onKeyUp: KeyboardEvent<T>->Void;
  @:optional var onFocus: FocusEvent<T>->Void;
  @:optional var onBlur: FocusEvent<T>->Void;
  @:optional var onChange: ChangeEvent<T>->Void;
  @:optional var onInput: SyntheticEvent<T>->Void;
  @:optional var onSubmit: SyntheticEvent<T>->Void;
  @:optional var onReset: SyntheticEvent<T>->Void;
  @:optional var onScroll: SyntheticEvent<T>->Void;
  @:optional var onLoad: SyntheticEvent<T>->Void;
  @:optional var onError: SyntheticEvent<T>->Void;
  @:optional var onAuxClick: MouseEvent<T>->Void;
  @:optional var onContextMenu: MouseEvent<T>->Void;
  @:optional var onMouseOut: MouseEvent<T>->Void;
  @:optional var onMouseOver: MouseEvent<T>->Void;
  @:optional var onDrag: DragEvent<T>->Void;
  @:optional var onDragEnd: DragEvent<T>->Void;
  @:optional var onDragEnter: DragEvent<T>->Void;
  @:optional var onDragLeave: DragEvent<T>->Void;
  @:optional var onDragOver: DragEvent<T>->Void;
  @:optional var onDragStart: DragEvent<T>->Void;
  @:optional var onDrop: DragEvent<T>->Void;
  @:optional var onPointerDown: PointerEvent<T>->Void;
  @:optional var onPointerMove: PointerEvent<T>->Void;
  @:optional var onPointerUp: PointerEvent<T>->Void;
  @:optional var onPointerCancel: PointerEvent<T>->Void;
  @:optional var onPointerEnter: PointerEvent<T>->Void;
  @:optional var onPointerLeave: PointerEvent<T>->Void;
  @:optional var onPointerOver: PointerEvent<T>->Void;
  @:optional var onPointerOut: PointerEvent<T>->Void;
  @:optional var onGotPointerCapture: PointerEvent<T>->Void;
  @:optional var onLostPointerCapture: PointerEvent<T>->Void;
  @:optional var onTouchStart: TouchEvent<T>->Void;
  @:optional var onTouchMove: TouchEvent<T>->Void;
  @:optional var onTouchEnd: TouchEvent<T>->Void;
  @:optional var onTouchCancel: TouchEvent<T>->Void;
  @:optional var onWheel: WheelEvent<T>->Void;
  @:optional var onCopy: ClipboardEvent<T>->Void;
  @:optional var onCut: ClipboardEvent<T>->Void;
  @:optional var onPaste: ClipboardEvent<T>->Void;
  @:optional var onCompositionStart: CompositionEvent<T>->Void;
  @:optional var onCompositionUpdate: CompositionEvent<T>->Void;
  @:optional var onCompositionEnd: CompositionEvent<T>->Void;
  @:optional var onAnimationStart: AnimationEvent<T>->Void;
  @:optional var onAnimationIteration: AnimationEvent<T>->Void;
  @:optional var onAnimationEnd: AnimationEvent<T>->Void;
  @:optional var onTransitionRun: TransitionEvent<T>->Void;
  @:optional var onTransitionStart: TransitionEvent<T>->Void;
  @:optional var onTransitionEnd: TransitionEvent<T>->Void;
  @:optional var onTransitionCancel: TransitionEvent<T>->Void;
  @:optional var onBeforeToggle: ToggleEvent<T>->Void;
  @:optional var onToggle: ToggleEvent<T>->Void;
  @:optional var onBeforeInput: SyntheticEvent<T>->Void;
  @:optional var onInvalid: SyntheticEvent<T>->Void;
  @:optional var onSelect: SyntheticEvent<T>->Void;
  @:optional var onScrollEnd: SyntheticEvent<T>->Void;
  @:optional var onAbort: SyntheticEvent<T>->Void;
  @:optional var onCanPlay: SyntheticEvent<T>->Void;
  @:optional var onCanPlayThrough: SyntheticEvent<T>->Void;
  @:optional var onDurationChange: SyntheticEvent<T>->Void;
  @:optional var onEmptied: SyntheticEvent<T>->Void;
  @:optional var onEncrypted: SyntheticEvent<T>->Void;
  @:optional var onEnded: SyntheticEvent<T>->Void;
  @:optional var onLoadedData: SyntheticEvent<T>->Void;
  @:optional var onLoadedMetadata: SyntheticEvent<T>->Void;
  @:optional var onLoadStart: SyntheticEvent<T>->Void;
  @:optional var onPause: SyntheticEvent<T>->Void;
  @:optional var onPlay: SyntheticEvent<T>->Void;
  @:optional var onPlaying: SyntheticEvent<T>->Void;
  @:optional var onProgress: SyntheticEvent<T>->Void;
  @:optional var onRateChange: SyntheticEvent<T>->Void;
  @:optional var onSeeked: SyntheticEvent<T>->Void;
  @:optional var onSeeking: SyntheticEvent<T>->Void;
  @:optional var onStalled: SyntheticEvent<T>->Void;
  @:optional var onSuspend: SyntheticEvent<T>->Void;
  @:optional var onTimeUpdate: SyntheticEvent<T>->Void;
  @:optional var onVolumeChange: SyntheticEvent<T>->Void;
  @:optional var onWaiting: SyntheticEvent<T>->Void;
}

/**
 * Shared HTML properties with HTML-only attributes such as `autoFocus`
 * (matching React's `HTMLAttributes<T>`, excluded from `SVGAttributes<T>`).
 */
@:genes.compilerInternal
@:genes.semanticOnly
typedef HtmlPropsOf<T> = {
  > DomPropsOf<T>,
  @:optional var accessKey: String;
  @:optional var autoCapitalize: String;
  @:optional var autoCorrect: String;
  @:optional var autoFocus: Bool;
  @:optional var enterKeyHint: String;
  @:optional var exportparts: String;
  @:optional var inert: Bool;
  @:optional var inputMode: String;
  @:optional var is: String;
  @:optional var itemID: String;
  @:optional var itemProp: String;
  @:optional var itemRef: String;
  @:optional var itemScope: Bool;
  @:optional var itemType: String;
  @:optional var nonce: String;
  @:optional var part: String;
  @:optional var popover: String;
  @:optional var slot: String;
  @:optional var translate: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef AnchorProps = {
  > HtmlPropsOf<AnchorElement>,
  @:optional var href: String;
  @:optional var target: String;
  @:optional var download: AttributeValue;
  @:optional var hrefLang: String;
  @:optional var media: String;
  @:optional var ping: String;
  @:optional var referrerPolicy: String;
  @:optional var rel: String;
  @:optional var type: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef ButtonProps = {
  > HtmlPropsOf<ButtonElement>,
  @:optional var disabled: Bool;
  @:optional var form: String;
  @:optional var formAction: FormActionValue;
  @:optional var formEncType: String;
  @:optional var formMethod: String;
  @:optional var formNoValidate: Bool;
  @:optional var formTarget: String;
  @:optional var name: String;
  @:optional var popoverTarget: String;
  @:optional var popoverTargetAction: String;
  @:optional var type: String;
  @:optional var value: FormValue;
}

/**
 * Native disclosure state for React's details element.
 *
 * An absent `open` prop leaves the browser default intact; false closes the
 * disclosure and true opens it. Keep this Boolean on the element-specific
 * contract so unrelated HTML elements do not acquire the attribute.
 */
@:genes.compilerInternal
@:genes.semanticOnly
typedef DetailsProps = {
  > HtmlProps,
  var ?open: Bool;
  @:optional var name: String;
}

/**
 * React's standard properties for the native HTML dialog element.
 *
 * The concrete `DialogElement` target keeps `onCancel` and `onClose`
 * callbacks useful in Haxe: their `currentTarget` exposes dialog operations
 * such as `close()` before any TypeScript is emitted. `closedby` follows the
 * lowercase property spelling in React 19's `DialogHTMLAttributes` contract.
 */
@:genes.compilerInternal
@:genes.semanticOnly
typedef DialogProps = {
  > HtmlPropsOf<DialogElement>,
  @:optional var closedby: String;
  @:optional var onCancel: SyntheticEvent<DialogElement>->Void;
  @:optional var onClose: SyntheticEvent<DialogElement>->Void;
  @:optional var open: Bool;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef FormProps = {
  > HtmlProps,
  @:optional var acceptCharset: String;
  @:optional var action: FormActionValue;
  @:optional var autoComplete: String;
  @:optional var encType: String;
  @:optional var method: String;
  @:optional var name: String;
  @:optional var noValidate: Bool;
  @:optional var target: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef InputProps = {
  > HtmlPropsOf<InputElement>,
  @:optional var accept: String;
  @:optional var alt: String;
  @:optional var autoComplete: String;
  @:optional var capture: AttributeValue;
  @:optional var checked: Bool;
  @:optional var defaultChecked: Bool;
  @:optional var defaultValue: FormValue;
  @:optional var disabled: Bool;
  @:optional var form: String;
  @:optional var formAction: FormActionValue;
  @:optional var formEncType: String;
  @:optional var formMethod: String;
  @:optional var formNoValidate: Bool;
  @:optional var formTarget: String;
  @:optional var height: NumberLike;
  @:optional var list: String;
  @:optional var max: NumberLike;
  @:optional var maxLength: Int;
  @:optional var min: NumberLike;
  @:optional var minLength: Int;
  @:optional var multiple: Bool;
  @:optional var name: String;
  @:optional var pattern: String;
  @:optional var placeholder: String;
  @:optional var popoverTarget: String;
  @:optional var popoverTargetAction: String;
  @:optional var readOnly: Bool;
  @:optional var required: Bool;
  @:optional var size: Int;
  @:optional var src: String;
  @:optional var step: NumberLike;
  @:optional var type: String;
  @:optional var value: FormValue;
  @:optional var width: NumberLike;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef SelectProps = {
  > HtmlProps,
  @:optional var autoComplete: String;
  @:optional var defaultValue: FormValue;
  @:optional var disabled: Bool;
  @:optional var form: String;
  @:optional var multiple: Bool;
  @:optional var name: String;
  @:optional var required: Bool;
  @:optional var size: Int;
  @:optional var value: FormValue;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef TextareaProps = {
  > HtmlProps,
  @:optional var autoComplete: String;
  @:optional var cols: Int;
  @:optional var defaultValue: String;
  @:optional var dirName: String;
  @:optional var disabled: Bool;
  @:optional var form: String;
  @:optional var maxLength: Int;
  @:optional var minLength: Int;
  @:optional var name: String;
  @:optional var placeholder: String;
  @:optional var readOnly: Bool;
  @:optional var required: Bool;
  @:optional var rows: Int;
  @:optional var value: String;
  @:optional var wrap: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef ImgProps = {
  > HtmlProps,
  @:optional var alt: String;
  @:optional var crossOrigin: String;
  @:optional var decoding: String;
  @:optional var fetchPriority: String;
  @:optional var height: NumberLike;
  @:optional var loading: String;
  @:optional var referrerPolicy: String;
  @:optional var sizes: String;
  @:optional var src: String;
  @:optional var srcSet: String;
  @:optional var useMap: String;
  @:optional var width: NumberLike;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef MediaProps = {
  > HtmlProps,
  @:optional var autoPlay: Bool;
  @:optional var controls: Bool;
  @:optional var controlsList: String;
  @:optional var crossOrigin: String;
  @:optional var loop: Bool;
  @:optional var muted: Bool;
  @:optional var playsInline: Bool;
  @:optional var preload: String;
  @:optional var src: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef LabelProps = {
  > HtmlProps,
  @:optional var form: String;
  @:optional var htmlFor: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef OptionProps = {
  > HtmlProps,
  @:optional var disabled: Bool;
  @:optional var label: String;
  @:optional var selected: Bool;
  @:optional var value: FormValue;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef TableCellProps = {
  > HtmlProps,
  @:optional var abbr: String;
  @:optional var colSpan: Int;
  @:optional var headers: String;
  @:optional var rowSpan: Int;
  @:optional var scope: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef ScriptProps = {
  > HtmlProps,
  @:optional var async: Bool;
  @:optional var blocking: String;
  @:optional var crossOrigin: String;
  @:optional var defer: Bool;
  @:optional var fetchPriority: String;
  @:optional var integrity: String;
  @:optional var noModule: Bool;
  @:optional var referrerPolicy: String;
  @:optional var src: String;
  @:optional var type: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef LinkProps = {
  > HtmlProps,
  @:optional var as: String;
  @:optional var blocking: String;
  @:optional var crossOrigin: String;
  @:optional var fetchPriority: String;
  @:optional var href: String;
  @:optional var hrefLang: String;
  @:optional var imageSizes: String;
  @:optional var imageSrcSet: String;
  @:optional var integrity: String;
  @:optional var media: String;
  @:optional var precedence: String;
  @:optional var referrerPolicy: String;
  @:optional var rel: String;
  @:optional var sizes: String;
  @:optional var type: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef MetaProps = {
  > HtmlProps,
  @:optional var charSet: String;
  @:optional var content: String;
  @:optional var httpEquiv: String;
  @:optional var media: String;
  @:optional var name: String;
  @:optional var property: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef IframeProps = {
  > HtmlProps,
  @:optional var allow: String;
  @:optional var allowFullScreen: Bool;
  @:optional var height: NumberLike;
  @:optional var loading: String;
  @:optional var name: String;
  @:optional var referrerPolicy: String;
  @:optional var sandbox: String;
  @:optional var src: String;
  @:optional var srcDoc: String;
  @:optional var width: NumberLike;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef AreaProps = {
  > HtmlProps,
  @:optional var alt: String;
  @:optional var coords: String;
  @:optional var download: AttributeValue;
  @:optional var href: String;
  @:optional var referrerPolicy: String;
  @:optional var shape: String;
  @:optional var target: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef BaseElementProps = {
  > HtmlProps,
  @:optional var href: String;
  @:optional var target: String;
}

/** The source of a `blockquote` or `q`. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef QuoteProps = {
  > HtmlProps,
  @:optional var cite: String;
}

/** The ref and the events carry the canvas, so `getContext` is available. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef CanvasProps = {
  > HtmlPropsOf<CanvasElement>,
  @:optional var height: NumberLike;
  @:optional var width: NumberLike;
}

/** Columns of a `col` or `colgroup`. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef ColProps = {
  > HtmlProps,
  @:optional var span: Int;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef DataElementProps = {
  > HtmlProps,
  @:optional var value: NumberLike;
}

/** The source and the time of a `del` or `ins`. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef EditProps = {
  > HtmlProps,
  @:optional var cite: String;
  @:optional var dateTime: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef EmbedProps = {
  > HtmlProps,
  @:optional var height: NumberLike;
  @:optional var src: String;
  @:optional var type: String;
  @:optional var width: NumberLike;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef FieldsetProps = {
  > HtmlProps,
  @:optional var disabled: Bool;
  @:optional var form: String;
  @:optional var name: String;
}

/** `value` is the number of the item in an `ol`. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef ListItemProps = {
  > HtmlProps,
  @:optional var value: Int;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef ImageMapProps = {
  > HtmlProps,
  @:optional var name: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef MeterProps = {
  > HtmlProps,
  @:optional var high: Float;
  @:optional var low: Float;
  @:optional var max: NumberLike;
  @:optional var min: NumberLike;
  @:optional var optimum: Float;
  @:optional var value: NumberLike;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef ObjectProps = {
  > HtmlProps,
  @:optional var data: String;
  @:optional var form: String;
  @:optional var height: NumberLike;
  @:optional var name: String;
  @:optional var type: String;
  @:optional var width: NumberLike;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef OrderedListProps = {
  > HtmlProps,
  @:optional var reversed: Bool;
  @:optional var start: Int;
  @:optional var type: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef OptgroupProps = {
  > HtmlProps,
  @:optional var disabled: Bool;
  @:optional var label: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef OutputProps = {
  > HtmlProps,
  @:optional var form: String;
  @:optional var htmlFor: String;
  @:optional var name: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef ProgressProps = {
  > HtmlProps,
  @:optional var max: NumberLike;
  @:optional var value: NumberLike;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef SlotProps = {
  > HtmlProps,
  @:optional var name: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef SourceProps = {
  > HtmlProps,
  @:optional var height: NumberLike;
  @:optional var media: String;
  @:optional var sizes: String;
  @:optional var src: String;
  @:optional var srcSet: String;
  @:optional var type: String;
  @:optional var width: NumberLike;
}

/** React 19 moves a `style` with `href` and `precedence` to the document head. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef StyleElementProps = {
  > HtmlProps,
  @:optional var blocking: String;
  @:optional var href: String;
  @:optional var media: String;
  @:optional var precedence: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef TimeProps = {
  > HtmlProps,
  @:optional var dateTime: String;
}

/** `default` is missing here, because it is a keyword in Haxe. */
@:genes.compilerInternal
@:genes.semanticOnly
typedef TrackProps = {
  > HtmlProps,
  @:optional var kind: String;
  @:optional var label: String;
  @:optional var src: String;
  @:optional var srcLang: String;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef VideoProps = {
  > MediaProps,
  @:optional var disablePictureInPicture: Bool;
  @:optional var disableRemotePlayback: Bool;
  @:optional var height: NumberLike;
  @:optional var poster: String;
  @:optional var width: NumberLike;
}

@:genes.compilerInternal
@:genes.semanticOnly
typedef SvgProps = {
  > DomPropsOf<SvgElement>,
  @:optional var fill: String;
  @:optional var stroke: String;

  /** React's camelCase spellings for SVG dash presentation attributes. */
  @:optional var strokeDasharray: NumberLike;

  @:optional var strokeDashoffset: NumberLike;
  @:optional var strokeWidth: NumberLike;
  @:optional var viewBox: String;
  @:optional var xmlns: String;
  @:optional var x: NumberLike;
  @:optional var y: NumberLike;
  @:optional var cx: NumberLike;
  @:optional var cy: NumberLike;
  @:optional var d: String;
  @:optional var height: NumberLike;
  @:optional var width: NumberLike;
  @:optional var points: String;
  @:optional var preserveAspectRatio: String;
  @:optional var r: NumberLike;
  @:optional var rx: NumberLike;
  @:optional var ry: NumberLike;
  @:optional var transform: String;
}

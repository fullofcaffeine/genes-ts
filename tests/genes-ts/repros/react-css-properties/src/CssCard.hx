import genes.react.CSSProperties;
import genes.react.Element;
import genes.react.OneOf3;
import genes.react.ReactProps.FormValue;
import genes.react.ReactProps.Key;
import genes.react.ReactProps.NumberLike;

typedef BoxProps<T> = {final value: T;}
typedef FramedProps = {final style: CSSProperties; final width: NumberLike;}
typedef CustomStyleToken = {final label: String; final size: Int;}

/** Ordinary styles that the former hand-written property list rejected. */
@:keep
class CssCard {
  public static function card(width: Int): Element
    return <div style={{
      boxShadow: "0 1px 2px rgba(0, 0, 0, 0.2)",
      cursor: "pointer",
      lineHeight: 1.5,
      fontWeight: 600,
      whiteSpace: "nowrap",
      inset: 0,
      top: "1rem",
      gridColumn: "1 / -1",
      aspectRatio: "16 / 9",
      display: "-webkit-box",
      WebkitBoxOrient: "vertical",
      WebkitLineClamp: 2,
      overflow: "hidden",
      width: width
    }}>card</div>;

  /** Control: properties that the former list already had. */
  public static function former(): Element
    return <p style={{color: "red", opacity: 0.5, zIndex: 2, marginTop: 4}}>text</p>;

  static function Box<T>(props: BoxProps<T>): Element
    return <p>box</p>;

  /** A component passes its own style and a text-or-number value on. */
  static function Framed(props: FramedProps): Element
    return <div style={props.style}><img width={props.width} alt="" /></div>;

  public static function framed(): Element
    return <Framed style={{lineHeight: 2, cursor: "pointer"}} width={40} />;

  /** Control: the literal gives `T` its fields, so each name is allowed. */
  public static function generic(): Element
    return <Box value={{"data-x": "1", id: "a"}} />;

  /** A typed function returns a style combining keyword and text-or-number properties. */
  public static function typedStyle(width: Int): CSSProperties
    return {
      position: "absolute",
      width: width,
      minWidth: "12rem",
      opacity: 0.75
    };

  /** Escaping array signatures keep `(string | number | number)[]` and `(string | number | string[])[]` in TS output. */
  public static function numberLikeList(width: NumberLike): Array<NumberLike>
    return [width, 24, 1.5];

  public static function formValueList(values: Array<FormValue>): Array<FormValue>
    return values;

  /** Typed style locals and union values built outside markup stay wrapper-free. */
  public static function outsideMarkup(width: Int): Element {
    final card: CSSProperties = {
      position: "absolute",
      width: "100%",
      opacity: 0.5,
      zIndex: 2
    };
    final rowKey: Key = "row-1";
    final imgWidth: NumberLike = "50%";
    final imgHeight: NumberLike = 24;
    final imgRatio: NumberLike = 1.5;
    final dynamicWidth: NumberLike = width > 0 ? width : "100%";
    final composedStyle: CSSProperties = {
      width: imgWidth,
      minWidth: dynamicWidth
    };
    final widths: Array<NumberLike> = numberLikeList(imgWidth);
    final formValues: Array<FormValue> = formValueList(["ready", ["a", "b"]]);
    final namedToken: CustomStyleToken = {label: "hero", size: 16};
    final widenedToken: OneOf3<String, Int, CustomStyleToken> = namedToken;
    final inputValue: FormValue = "ready";
    final selectValue: FormValue = ["a", "b"];
    final narrowedKind = Std.isOfType(imgWidth, String)
      && js.Syntax.typeof(imgHeight) == "number" ? "ok" : "bad";
    return
      <div key={rowKey} style={card} data-widths={Std.string(widths.length)}
      data-forms={Std.string(formValues.length)} data-narrowed={narrowedKind}
      data-token={widenedToken != null ? "present" : "missing"}>
      <span style={typedStyle(width)}>sized</span>
      <span style={composedStyle}>composed</span>
      <img width={imgWidth} height={imgHeight} alt="" />
      <img width={imgRatio} alt="" />
      <input defaultValue={inputValue} />
      <select defaultValue={selectValue} multiple={true} />
    </div>;
  }

  /** Strict null-safety parity for typed styles and union values outside markup. */
  @:nullSafety(Strict)
  public static function strictOutsideMarkup(width: Int): CSSProperties {
    final w: NumberLike = width > 0 ? width : "100%";
    final sizes: Array<NumberLike> = [w, 12, 1.5];
    final first: NumberLike = sizes.length > 0 ? sizes[0] : "0";
    return {
      position: "relative",
      width: first,
      opacity: 1
    };
  }
}

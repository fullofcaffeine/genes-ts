import genes.react.CSSProperties;
import genes.react.Element;
import genes.react.ReactProps.NumberLike;

typedef BoxProps<T> = {final value: T;}
typedef FramedProps = {final style: CSSProperties; final width: NumberLike;}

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
}

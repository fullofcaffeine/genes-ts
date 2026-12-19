import genes.react.Element;
import genes.react.Node;
import haxe.ds.ReadOnlyArray;

typedef Row = {final tip: Null<String>; final count: Int;}

typedef Details = {
  final note: Null<String>;
  final ratio: Float;
  @:optional final row: Row;
}

typedef Boxed<T> = {final value: Null<T>; final size: Int;}
typedef PanelProps = {final details: Null<Details>;}
typedef ListProps = {final rows: ReadOnlyArray<Row>; final names: Array<Null<String>>;}
typedef SlotProps = {final slot: {final icon: Node; final label: String;};}
typedef GenericProps<T> = {final first: T; final box: Boxed<T>;}
typedef GenericListProps<T> = {final first: T; final items: Array<T>; final last: T;}

/** Each prop object below has a `null` that takes its type from the prop. */
@:keep
class NestedNull {
  static function Panel(props: PanelProps): Element {
    final details = props.details;
    return
      <p>{details == null ? "none" : (details.note ?? "no note") + " " + details.ratio}</p>;
  }

  static function List(props: ListProps): Element
    return <p>{[for (row in props.rows) (row.tip ?? "no tip") + row.count].join(",") + " " + props.names.length}</p>;

  static function Slot(props: SlotProps): Element
    return <p>{props.slot.icon}{props.slot.label}</p>;

  static function Generic<T>(props: GenericProps<T>): Element
    return <p>{props.box.value == null ? "empty" : "full"}</p>;

  static function GenericList<T>(props: GenericListProps<T>): Element
    return <p>{props.items.length}</p>;

  public static function object(): Element
    return <Panel details={{note: null, ratio: 1.5}} />;

  public static function deep(): Element
    return <Panel details={{note: "n", ratio: 2.5, row: {tip: null, count: 1}}} />;

  public static function choice(on: Bool): Element
    return <Panel details={on ? {note: null, ratio: 1.5} : {note: null, ratio: 2.5}} />;

  public static function list(): Element
    return <List rows={[{tip: null, count: 1}]} names={[null]} />;

  public static function mixedList(): Element
    return <List rows={[{tip: null, count: 1}, {tip: "tip", count: 2}]} names={[null, "a", null]} />;

  public static function slot(): Element
    return <Slot slot={{icon: null, label: "label"}} />;

  /** `first` comes first, so it fixes the type parameter for `box`. */
  public static function generic(): Element
    return <Generic first={"a"} box={{value: null, size: 1}} />;

  /** Here the type parameter of this function is the type of the `null`. */
  public static function genericAround<T>(item: T): Element
    return <Generic first={item} box={{value: null, size: 1}} />;

  /**
   * Haxe gives this `null` the type of its neighbour, so HXX leaves it alone.
   * It must not change what `T` means for `last`.
   */
  public static function genericList(): Element
    return <GenericList first={"a"} items={[null, "b"]} last={"c"} />;

  public static function genericListAround<T>(item: T): Element
    return <GenericList first={item} items={[null, item]} last={item} />;
}

import genes.react.Element;

interface MeterBase {
  @:native("aria-level") var ariaLevel: Int;
}

/** The component below reads only `label`, so `-dce full` removes the rest. */
interface MeterProps extends MeterBase {
  var label: String;
  @:optional var tone: String;
  @:native("data-count") var dataCount: Int;
}

/** A spread value whose fields no code reads either. */
interface WrongCount {
  @:native("data-count") var dataCount: String;
}

/** A spread value without a type that any `data-*` name accepts. */
interface WrongRows {
  @:native("data-rows") var dataRows: Array<String>;
}

typedef PlainMeterProps = {
  final label: String;
}

/**
 * Sets fields that a component declares and does not read.
 *
 * Why: `-dce full` removes an unread field of an ordinary interface before HXX
 * checks the tags. The name then looked undeclared. An `aria-*` or `data-*`
 * name was accepted with a wrong value, and any other name was rejected.
 *
 * What: each define below selects one wrong tag. The harness compiles this
 * source with `-dce full` and with `-dce no`, and expects the same answer.
 */
// The Haxe formatter does not yet understand component HXX reliably.
// @formatter:off
class UnreadPropsMain {
  static function main() {
    #if unread_own_wrong
    final value = <Meter label="a" aria-level={1} data-count="wrong" />;
    #elseif unread_inherited_wrong
    final value = <Meter label="a" aria-level="wrong" data-count={2} />;
    #elseif unread_required_missing
    final value = <Meter label="a" aria-level={1} />;
    #elseif unread_spread_wrong
    final spread: WrongCount = cast {};
    final value = <Meter label="a" aria-level={1} {...spread} />;
    #elseif unread_spread_undeclared
    final spread: WrongRows = cast {};
    final value = <PlainMeter label="a" {...spread} />;
    #else
    final value = <Meter label="a" tone="b" aria-level={1} data-count={2} />;
    #end
    trace(value);
  }

  static function Meter(props: MeterProps): Element {
    return <p>{props.label}</p>;
  }

  static function PlainMeter(props: PlainMeterProps): Element {
    return <p>{props.label}</p>;
  }
}

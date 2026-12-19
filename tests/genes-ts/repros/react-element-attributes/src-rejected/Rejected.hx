import genes.react.Element;
import genes.react.JSX.*;

/** Each build selects one use that HXX must reject. */
class Rejected {
  static function draw(event: genes.react.MouseEvent<js.html.CanvasElement>): Void {}

  static function move(event: genes.react.PointerEvent<genes.react.DomElement>): Void {}

  static function pasteInput(event: genes.react.ClipboardEvent<js.html.InputElement>): Void {}

  /** A focus event has all members of a change event, but it is not one. */
  static function change(event: genes.react.ChangeEvent<js.html.InputElement>): Void {}

  static function main() {
    #if wrong_type
    final element: Element = jsx('<progress value={true} />');
    #elseif other_element
    final element: Element = jsx('<ul start={2} />');
    #elseif obsolete
    final element: Element = jsx('<table cellPadding={2} />');
    #elseif wrong_ref
    final element: Element = jsx('<canvas ref={(input: js.html.InputElement) -> {}} />');
    #elseif canvas_handler
    final element: Element = jsx('<div onClick={draw} />');
    #elseif other_event
    final element: Element = jsx('<div onPaste={move} />');
    #elseif too_exact
    final element: Element = jsx('<div onClick={move} />');
    #elseif other_target
    final element: Element = jsx('<div onPaste={pasteInput} />');
    #elseif similar_event
    final element: Element = jsx('<input onFocus={change} />');
    #end
    trace(element);
  }
}

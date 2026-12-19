import genes.react.Element;
import genes.react.JSX.*;

/** Each build selects one use that HXX must reject. */
class Rejected {
  static function draw(event: genes.react.MouseEvent<js.html.CanvasElement>): Void {}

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
    #end
    trace(element);
  }
}

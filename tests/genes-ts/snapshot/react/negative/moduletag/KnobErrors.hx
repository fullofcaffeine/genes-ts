package moduletag;

import genes.react.Element;
#if hxx_negative_module_tag_private_field
import moduletag.KnobFields.PrivateKnob.Knob;
#elseif hxx_negative_module_tag_macro_function
import moduletag.KnobFields.MacroKnob.Knob;
#end

/**
 * Negative cases for `genes.react.internal.HxxComponentTag`, one per build
 * define.
 *
 * Module `moduletag.Knob` declares the module-level function `Knob`, and a
 * tag `<Knob>` in this package names it when Haxe finds nothing named
 * `Knob` (Haxe reports `Unknown identifier : Knob`). In each case here the
 * name `Knob` exists but fails to type for another reason. The tag must
 * then fail with Haxe's own error at the tag, as the expression `Knob` does,
 * and must not become the module function:
 *
 * - `hxx_negative_module_tag_static_access`: an instance field, used in a
 *   static function (`Cannot access Knob in static function`);
 * - `hxx_negative_module_tag_private_field`: an imported private field
 *   (`Cannot access private field Knob`);
 * - `hxx_negative_module_tag_macro_function`: an imported macro function
 *   (`Macro functions must be called immediately`);
 * - `hxx_negative_module_tag_type_parameter`: a type parameter
 *   (`Only @:const type parameters on @:generic classes can be used as
 *   value`).
 *
 * `yarn test:genes-ts:hxx-diagnostic-ranges` compiles this class with each
 * define and checks the message and the range of the tag name. Without a
 * define, `render` is a valid use of the module function.
 */
class KnobErrors {
  #if hxx_negative_module_tag_static_access
  function Knob(props: {final turns: Int;}): Element {
    return <i>{props.turns}</i>;
  }
  #end

  public static function render(): Element {
    return <Knob turns={1} />;
  }

  #if hxx_negative_module_tag_type_parameter
  static function generic<Knob>(): Element {
    return <Knob turns={2} />;
  }
  #end
}

package moduletag;

/**
 * Holds a field `Knob` that `KnobErrors` imports
 * (`hxx_negative_module_tag_private_field`). The field is private, so
 * another module cannot use it, even after it imports it.
 */
class PrivateKnob {
  static function Knob(props: {final turns: Int;}): String {
    return Std.string(props.turns);
  }
}

/**
 * Holds a macro function `Knob` that `KnobErrors` imports
 * (`hxx_negative_module_tag_macro_function`). Haxe allows a macro function
 * only as a call, not as a value such as a tag.
 */
class MacroKnob {
  public static macro function Knob(props: haxe.macro.Expr): haxe.macro.Expr {
    return props;
  }
}

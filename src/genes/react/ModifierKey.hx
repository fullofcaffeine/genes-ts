package genes.react;

/** A key that `event.getModifierState(CapsLock)` can ask for. */
@:ts.type("import('react').ModifierKey")
enum abstract ModifierKey(String) to String {
  final Alt = 'Alt';
  final AltGraph = 'AltGraph';
  final CapsLock = 'CapsLock';
  final Control = 'Control';
  final Fn = 'Fn';
  final FnLock = 'FnLock';
  final Hyper = 'Hyper';
  final Meta = 'Meta';
  final NumLock = 'NumLock';
  final ScrollLock = 'ScrollLock';
  final Shift = 'Shift';
  final Super = 'Super';
  final Symbol = 'Symbol';
  final SymbolLock = 'SymbolLock';
}

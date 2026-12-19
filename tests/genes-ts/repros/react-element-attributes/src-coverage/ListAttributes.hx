#if macro
import haxe.macro.Context;
import haxe.macro.Type;
import haxe.macro.TypeTools;

/** Writes what HXX accepts for each tag, and its event types, to a JSON file. */
class ListAttributes {
  public static function write(path: String): Void
    Context.onAfterInitMacros(() -> {
      final tags: Array<{tag: String, names: Array<String>}> = [];
      final handlers: Array<{tag: String, name: String, event: String}> = [];
      final events: Map<String, Array<String>> = [];
      final keyChecks: Map<String, String> = [];
      switch Context.getType("genes.react.IntrinsicElements") {
        case TInst(_.get().statics.get() => fields, _):
          for (field in fields)
            for (entry in field.meta.extract(":genes.jsxIntrinsic"))
              switch [entry.params[0].expr, Context.follow(field.type)] {
                case [EConst(CString(tag)), TAnonymous(_.get()
                  .fields => props)]:
                  tags.push({tag: tag, names: [for (prop in props) prop.name]});
                  for (prop in props) {
                    final event = eventOf(prop.type);
                    if (event == null)
                      continue;
                    handlers.push({
                      tag: tag,
                      name: prop.name,
                      event: event.name
                    });
                    final fields = membersOf(event);
                    events[event.name] = [for (field in fields) field.name];
                    for (field in fields)
                      if (field.name == "getModifierState")
                        keyChecks[event.name] = TypeTools.toString(field.type);
                  }
                default:
              }
        default:
      }
      sys.io.File.saveContent(path, haxe.Json.stringify({
        tags: tags,
        handlers: handlers,
        events: [
          for (name => names in events)
            {
              name: name,
              members: names
            }
        ].concat([
          for (name in ["Touch", "TouchList"])
            {
              name: name,
              members: [
                for (field in membersOf(classOf(Context.getType('genes.react.$name'))))
                  field.name
              ]
            }
          ]),
        keys: modifierKeys(),
        keyChecks: [for (name => type in keyChecks) [name, type]]
      }));
    });

  /** The event class that a handler such as `MouseEvent<T>->Void` gets. */
  static function eventOf(type: Type): Null<ClassType>
    return switch Context.follow(type) {
      case TAbstract(_.get().name => "Null", [inner]): eventOf(inner);
      case TFun([{t: TInst(_.get() => event, _)}], _)
        if (StringTools.endsWith(event.name, "Event")):
        event;
      default: null;
    }

  static function membersOf(type: ClassType): Array<ClassField>
    return type.fields.get()
      .concat(type.superClass == null ? [] : membersOf(type.superClass.t.get()));

  static function classOf(type: Type): ClassType
    return switch type {
      case TInst(_.get() => found, _): found;
      default: throw 'A class was expected';
    }

  /** The texts of all `ModifierKey` values. */
  static function modifierKeys(): Array<String>
    return switch Context.getType("genes.react.ModifierKey") {
      case TAbstract(_.get().impl.get().statics.get() => fields, _): [
          for (field in fields)
            switch field.expr()?.expr {
              case TConst(TString(text)) |
                TCast({expr: TConst(TString(text))}, _):
                text;
              default:
                continue;
            }
        ];
      default: throw 'An abstract was expected';
    }
}
#end

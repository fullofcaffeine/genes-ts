#if macro
import haxe.macro.Context;

/** Writes the attributes that HXX accepts for each tag to a JSON file. */
class ListAttributes {
  public static function write(path: String): Void
    Context.onAfterInitMacros(() -> {
      final tags: Map<String, Array<String>> = [];
      switch Context.getType("genes.react.IntrinsicElements") {
        case TInst(_.get().statics.get() => fields, _):
          for (field in fields)
            for (entry in field.meta.extract(":genes.jsxIntrinsic"))
              switch [entry.params[0].expr, Context.follow(field.type)] {
                case [EConst(CString(tag)), TAnonymous(_.get()
                  .fields => props)]:
                  tags[tag] = [for (prop in props) prop.name];
                default:
              }
        default:
      }
      sys.io.File.saveContent(path, haxe.Json.stringify([
        for (tag => names in tags)
          {
            tag: tag,
            names: names
          }
      ]));
    });
}
#end

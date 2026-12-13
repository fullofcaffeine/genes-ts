package genes;

#if macro
import genes.PublicSurface.PublicMember;
import genes.PublicSurface.PublicTypeUse;
import genes.incremental.KeptRecords;
import genes.incremental.ModuleFingerprint;
import haxe.ds.ReadOnlyArray;
import haxe.macro.Context;
import haxe.macro.Expr.Position;
import haxe.macro.Type;

using haxe.macro.TypeTools;

/**
 * The compare mode of `PublicSurface`: for each surface that a consumer reads,
 * it compares the surface that kept buckets would supply (`reuse`) against the
 * surface captured freshly in this request, and counts each difference.
 *
 * Why: with `-D genes.dev_incremental` and `afterTyping: "reuse"`,
 * `PublicSurface` reuses surfaces from `KeptBuckets` made in earlier requests.
 * A defective keep rule would feed stale members, parent applications, generic
 * parameters, or typedef targets into dependency planning and emitters.
 * Compare mode (`afterTyping: "compare"`) checks every queried surface against
 * a fresh capture without affecting emitted output.
 *
 * What: `kept` holds the map that `reuse` would build: the replayed
 * `PublicSurface` for each kept declaration and the fresh `PublicSurface` for
 * each rejected declaration, in declaration order. `PublicSurface.forClass`
 * and `PublicSurface.forTypedef` call `compare` on the first lookup of each
 * owner key. Every structural fact except the lazy member body (`expr`) is
 * compared; reading `expr` would defeat lazy body reads and is unused in the
 * TypeScript profile.
 *
 * Lifetime: request-local only. `PublicSurface.install()` drops it at the
 * start of each compilation.
 */
class PublicSurfaceComparison {
  /** The map that a request with reuse on would answer from. */
  public final kept: Map<String, PublicSurface> = new Map();

  final counts: KeptRecords;
  final compared: Map<String, Bool> = new Map();

  /** `counts` receives the number of compared queries and each failure. */
  public function new(counts: KeptRecords) {
    this.counts = counts;
  }

  /** Puts one kept or freshly captured surface into the simulated reuse map. */
  public function replay(surface: PublicSurface): Void {
    kept.set(surface.ownerKey, surface);
  }

  /**
   * Compares the pre-DCE surface that `reuse` would have for `key` against
   * the pre-DCE surface captured freshly in this request.
   *
   * Each key is compared at most once per request. When both answers are
   * `null` (neither path captured the declaration before DCE, so both fall
   * back identically in `forClass`/`forTypedef`), the answers agree.
   */
  public function compare(key: String, keptSurface: Null<PublicSurface>,
      newSurface: Null<PublicSurface>): Void {
    if (compared.exists(key))
      return;
    compared.set(key, true);
    counts.countCompareQuery();
    if (keptSurface == null && newSurface == null)
      return;
    final keptText = surfaceText(keptSurface);
    final newText = surfaceText(newSurface);
    if (keptText != newText)
      counts.countCompareFailure('surface $key: kept $keptText; new capture $newText');
  }

  static function surfaceText(surface: Null<PublicSurface>): String {
    if (surface == null)
      return 'none';
    return Std.string(surface.kind)
      + ' '
      + surface.ownerKey
      + ' mod='
      + surface.module
      + ' name='
      + surface.name
      + ' priv='
      + (surface.isPrivate ? '1' : '0')
      + ' pos='
      + posText(surface.pos)
      + ' params=['
      + paramsText(surface.parameters)
      + '] super='
      + typeUseText(surface.superClass)
      + ' ifaces=['
      +
      [for (parent in surface.declaredInterfaces) typeUseText(parent)].join(',')
        + '] alias='
        + typeText(surface.aliasType)
        + ' ctor='
        + memberText(surface.constructor)
        + ' inst=['
        +
        [for (member in surface.declaredInstanceMembers) memberText(member)].join(';') +
          '] stat=[' +
          [for (member in surface.declaredStaticMembers) memberText(member)].join(';') +
          ']';
  }

  static function memberText(member: Null<PublicMember>): String {if (member == null)
    return 'none';
    return member.name + ':' + typeText(member.type) + '|k='
      + Std.string(member.kind) + '|s=' + (member.isStatic ? '1' : '0')
      + '|c=' + (member.isConstructor ? '1' : '0') + '|o='
      + Std.string(member.ownership) + '|f=' + (member.isFinal ? '1' : '0')
      + '|g=' + (member.isCompilerGenerated ? '1' : '0')
      + #if (haxe_ver >= 4.2) '|a=' + (member.isAbstract ? '1' : '0') +
      #end '|d='
    + (member.doc == null ? 'none' : member.doc)
    + '|p='
    + posText(member.pos)
    + '|tp=['
    + paramsText(member.parameters)
    + ']|m='
    + ModuleFingerprint.metaText(member.meta, true)
    + '|ov=['
    + [for (signature in member.overloads) memberText(signature)].join(',')
      + ']';
  }

  static function typeUseText(use: Null<PublicTypeUse>): String {
    if (use == null)
      return 'none';
    return use.type.toString()
      + '<'
      + [for (argument in use.arguments) typeText(argument)].join(',') + '>';
  }

  static function paramsText(params: ReadOnlyArray<TypeParameter>): String {
    return [
      for (param in params) {
        final details = switch param.t {
          case TInst(ref, _):
            final cl = ref.get();
            final constraints = switch cl.kind {
              case KTypeParameter(list):
                [for (constraint in list) typeText(constraint)].join('&');
              default:
                '';
            };
            '($constraints|' + ModuleFingerprint.metaText(cl.meta, true) + ')';
          default:
            '';
        };
        param.name + ':' + typeText(param.t) + details;
      }
    ].join(',');
  }

  static function posText(pos: Position): String {
    final info = Context.getPosInfos(pos);
    return info.file + ':' + info.min + ':' + info.max;
  }

  static function typeText(type: Null<Type>): String {
    return type == null ? 'none' : type.toString();
  }
}
#end

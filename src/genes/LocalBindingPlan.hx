package genes;

#if macro
import haxe.ds.ObjectMap;
import haxe.macro.Context;
import haxe.macro.Expr.Binop;
import haxe.macro.Expr.Position;
import haxe.macro.Expr.Unop;
import haxe.macro.Type;

using haxe.macro.TypedExprTools;

/** One leading comment relocated onto a compiler-hoisted temporary's initializer. */
typedef RelocatedLeadingComment = {
  final text: String;
  final pos: Position;
}

/**
 * Records which typed local bindings are reassigned after declaration, and
 * whether Haxe hoisted a temporary initializer out of a `LeadingComment.value`
 * marker call.
 *
 * Why
 * ---
 * Haxe 4.3 exposes finality to its own typer but not through the public
 * `haxe.macro.TVar` API used by custom generators. Target printers therefore
 * cannot reliably distinguish source `final` from source `var` by inspecting
 * one declaration. They can, however, prove the stronger output fact that an
 * initialized binding has no write anywhere in the complete typed module.
 *
 * Haxe's expression-flattening pass can also hoist a call argument out of
 * `LeadingCommentMarker.__emit(text, value)` when the marker is wrapped in an
 * abstract conversion inside a JSX child carrier (`var tmp = __(msg, d); ...
 * cast __emit(text, tmp)`, genes-7zgc). Recording that single-use compiler
 * temporary here lets both emitters re-attach the block comment directly
 * before the hoisted call without moving code or mutating cached typed
 * expressions.
 *
 * What
 * ----
 * A local is mutable when the typed tree assigns to it, applies an assignment
 * operator, or increments/decrements it. Writes through an array or object
 * stored in the local do not rebind the local itself and therefore do not
 * count. Printers combine this fact with initializer presence: JavaScript
 * `const` always requires an initializer.
 *
 * Leading-comment relocation activates only when a module contains at least
 * one `LeadingCommentMarker.__emit` call, and only for a non-reassigned,
 * single-read compiler temporary whose initializer position lies strictly
 * inside the marker call's source span.
 *
 * How
 * ---
 * `LocalBindingPlanBuilder` walks every retained field, class initializer, and
 * main expression, including nested functions, before source emission. Local
 * identity is the stable Haxe `TVar.id`; names and source positions never
 * participate in mutability decisions. TypeScript, TSX, and classic JavaScript
 * consume the same plan, so they cannot disagree about `const` versus `let` or
 * relocated leading comments.
 *
 * A local passed into a `js.Syntax.code` or legacy `__js__` placeholder is
 * conservatively mutable because the opaque template may use that placeholder
 * as an assignment target. Raw text that guesses an emitted local name remains
 * outside this typed-tree proof and must not mutate Haxe locals.
 */
final class LocalBindingPlan {
  final reassignedLocalIds: Map<Int, Bool>;
  final hoistedLeadingComments: Null<Map<Int, Array<RelocatedLeadingComment>>>;
  final relocatedLeadingCommentCallees: Null<ObjectMap<TypedExpr, Bool>>;

  public static function build(module: Module): LocalBindingPlan {
    return new LocalBindingPlanBuilder().build(module);
  }

  public function new(reassignedLocalIds: Map<Int, Bool>,
      ?hoistedLeadingComments: Map<Int, Array<RelocatedLeadingComment>>,
      ?relocatedLeadingCommentCallees: ObjectMap<TypedExpr, Bool>) {
    this.reassignedLocalIds = reassignedLocalIds;
    this.hoistedLeadingComments = hoistedLeadingComments;
    this.relocatedLeadingCommentCallees = relocatedLeadingCommentCallees;
  }

  /** Whether the typed program writes this local after its declaration. */
  public function isReassigned(local: TVar): Bool {
    return reassignedLocalIds.exists(local.id);
  }

  /** Whether an initialized local can use an ES2015 `const` declaration. */
  public function canUseConst(local: TVar, hasInitializer: Bool): Bool {
    return hasInitializer && !isReassigned(local);
  }

  /** Leading comments relocated onto `local`'s initializer, in outer-to-inner order. */
  public function hoistedLeadingCommentsFor(local: TVar): Null<Array<RelocatedLeadingComment>> {
    return
      hoistedLeadingComments == null ? null : hoistedLeadingComments.get(local.id);
  }

  /** True when `callee` belongs to a `LeadingCommentMarker.__emit` call whose comment moved to its hoisted temp. */
  public function isRelocatedLeadingComment(callee: TypedExpr): Bool {
    return relocatedLeadingCommentCallees != null
      && relocatedLeadingCommentCallees.exists(callee);
  }
}

/** Mutable source-order collector discarded after the immutable plan is built. */
private final class LocalBindingPlanBuilder {
  final reassignedLocalIds: Map<Int, Bool> = [];
  var hasLeadingComments = false;

  public function new() {}

  public function build(module: Module): LocalBindingPlan {
    for (member in module.members)
      switch member {
        case MClass(cl, _, fields):
          for (field in fields)
            if (field.expr != null)
              visit(field.expr);
          if (cl.init != null)
            visit(cl.init);
        case MMain(expression):
          visit(expression);
        case MEnum(_, _) | MType(_, _):
      }
    if (!hasLeadingComments)
      return new LocalBindingPlan(reassignedLocalIds);
    final relocations = collectLeadingCommentRelocations(module,
      reassignedLocalIds);
    return new LocalBindingPlan(reassignedLocalIds, relocations.byLocalId,
      relocations.relocatedCallees);
  }

  function visit(expression: TypedExpr): Void {
    switch expression.expr {
      case TBinop(OpAssign | OpAssignOp(_), target, value):
        recordTarget(target);
        visit(target);
        visit(value);
      case TUnop(OpIncrement | OpDecrement, _, target):
        recordTarget(target);
        visit(target);
      case TCall(callee, arguments):
        if (CompilerInternal.isLeadingCommentMarkerCallee(callee))
          hasLeadingComments = true;
        switch callee.expr {
          case TField(_,
            FStatic(_.get() => {module: 'js.Syntax'},
              _.get() => {name: 'code'})) |
            TIdent('__js__'):
            // A raw placeholder is a value expression in the typed tree but may be
            // placed on the left of `=`, `++`, `for (... in ...)`, or another
            // target-only write. Keep every passed local mutable rather than parse
            // or partially trust the opaque target-language string.
            for (index in 1...arguments.length)
              recordTarget(arguments[index]);
          default:
        }
        visit(callee);
        for (argument in arguments)
          visit(argument);
      default:
        genes.incremental.RequestMeasure.plannerNode();
        expression.iter(visit);
    }
  }

  function recordTarget(target: TypedExpr): Void {
    switch unwrap(target).expr {
      case TLocal(local):
        reassignedLocalIds.set(local.id, true);
      default:
    }
  }

  static function collectLeadingCommentRelocations(module: Module,
      reassignedLocalIds: Map<Int, Bool>): {
    final byLocalId: Null<Map<Int, Array<RelocatedLeadingComment>>>;
    final relocatedCallees: Null<ObjectMap<TypedExpr, Bool>>;
  } {
    final varInits = new Map<Int, {
      local: TVar,
      declPos: Position,
      init: TypedExpr
    }>();
    final declCounts = new Map<Int, Int>();
    final readCounts = new Map<Int, Int>();
    final markerCalls: Array<{
      call: TypedExpr,
      callee: TypedExpr,
      marker: CompilerInternal.LeadingCommentMarkerCall
    }> = [];
    function collect(expression: TypedExpr): Void {
      switch expression.expr {
        case TVar(local, init):
          declCounts.set(local.id, (declCounts.get(local.id) ?? 0) + 1);
          if (init != null) {
            varInits.set(local.id, {
              local: local,
              declPos: expression.pos,
              init: init
            });
            collect(init);
          }
        case TLocal(local):
          readCounts.set(local.id, (readCounts.get(local.id) ?? 0) + 1);
        case TCall(callee, arguments):
          final marker = CompilerInternal.leadingCommentMarkerCall(callee,
            arguments);
          if (marker != null)
            markerCalls.push({
              call: expression,
              callee: callee,
              marker: marker
            });
          collect(callee);
          for (argument in arguments)
            collect(argument);
        default:
          expression.iter(collect);
      }
    }
    for (member in module.members)
      switch member {
        case MClass(cl, _, fields):
          for (field in fields)
            if (field.expr != null)
              collect(field.expr);
          if (cl.init != null)
            collect(cl.init);
        case MMain(expression):
          collect(expression);
        case MEnum(_, _) | MType(_, _):
      }
    if (markerCalls.length == 0)
      return {byLocalId: null, relocatedCallees: null};

    final byLocalId = new Map<Int, Array<RelocatedLeadingComment>>();
    final relocatedCallees = new ObjectMap<TypedExpr, Bool>();
    for (entry in markerCalls) {
      if (relocatedCallees.exists(entry.callee))
        continue;
      final chain: Array<{
        call: TypedExpr,
        callee: TypedExpr,
        text: String,
        pos: Position
      }> = [];
      var current: TypedExpr = entry.call;
      while (true) {
        final unwrapped = unwrap(current);
        switch unwrapped.expr {
          case TCall(callee, arguments):
            final marker = CompilerInternal.leadingCommentMarkerCall(callee,
              arguments);
            if (marker == null)
              break;
            chain.push({
              call: unwrapped,
              callee: callee,
              text: marker.text,
              pos: callee.pos
            });
            current = marker.value;
          default:
            break;
        }
      }
      if (chain.length == 0)
        continue;
      final innermost = unwrap(current);
      final local = switch innermost.expr {
        case TLocal(found): found;
        default: null;
      };
      if (local == null)
        continue;
      var boundPos = chain[chain.length - 1].call.pos;
      var targetId = -1;
      var currentLocal = local;
      var pendingInner: Array<{
        call: TypedExpr,
        callee: TypedExpr,
        text: String,
        pos: Position
      }> = [];
      final visited = new Map<Int, Bool>();
      while (!visited.exists(currentLocal.id)) {
        visited.set(currentLocal.id, true);
        if (reassignedLocalIds.exists(currentLocal.id)
          || declCounts.get(currentLocal.id) != 1
          || readCounts.get(currentLocal.id) != 1)
          break;
        final decl = varInits.get(currentLocal.id);
        if (decl == null
          || !isCompilerTemp(decl.local)
          || !samePosition(decl.declPos, decl.init.pos)
          || !containsPosition(boundPos, decl.init.pos))
          break;
        if (pendingInner.length > 0) {
          for (item in pendingInner)
            chain.push(item);
          pendingInner = [];
        }
        targetId = currentLocal.id;
        final initUnwrapped = unwrap(decl.init);
        switch initUnwrapped.expr {
          case TLocal(prev):
            currentLocal = prev;
          case TCall(_, _):
            // Step through a nested `LeadingCommentMarker.__emit` chain inside
            // a hoisted intermediate temp (e.g. two nested abstract casts).
            // Only fold un-relocated inner markers into `chain` if the inner
            // payload also resolves to a valid hoisted temp.
            var innerCursor: TypedExpr = initUnwrapped;
            var innerBound = boundPos;
            var steppedInner = false;
            var validContainment = true;
            final candidateInner: Array<{
              call: TypedExpr,
              callee: TypedExpr,
              text: String,
              pos: Position
            }> = [];
            while (true) {
              final nextUnwrapped = unwrap(innerCursor);
              switch nextUnwrapped.expr {
                case TCall(innerCallee, innerArgs):
                  final innerMarker = CompilerInternal.leadingCommentMarkerCall(innerCallee,
                    innerArgs);
                  if (innerMarker == null)
                    break;
                  if (!containsPosition(innerBound, nextUnwrapped.pos)) {
                    validContainment = false;
                    break;
                  }
                  steppedInner = true;
                  innerBound = nextUnwrapped.pos;
                  if (!relocatedCallees.exists(innerCallee)) {
                    candidateInner.push({
                      call: nextUnwrapped,
                      callee: innerCallee,
                      text: innerMarker.text,
                      pos: innerCallee.pos
                    });
                  }
                  innerCursor = innerMarker.value;
                default:
                  break;
              }
            }
            if (!steppedInner || !validContainment)
              break;
            switch unwrap(innerCursor).expr {
              case TLocal(prev):
                boundPos = innerBound;
                pendingInner = candidateInner;
                currentLocal = prev;
              default:
                break;
            }
          default:
            break;
        }
      }
      if (targetId < 0)
        continue;
      final newItems: Array<RelocatedLeadingComment> = [];
      for (item in chain) {
        relocatedCallees.set(item.callee, true);
        newItems.push({text: item.text, pos: item.pos});
      }
      final existing = byLocalId.get(targetId);
      if (existing == null)
        byLocalId.set(targetId, newItems);
      else
        byLocalId.set(targetId, newItems.concat(existing));
    }
    return byLocalId.keys().hasNext() ? {
      byLocalId: byLocalId,
      relocatedCallees: relocatedCallees
    } : {byLocalId: null, relocatedCallees: null};
  }

  static function isCompilerTemp(local: TVar): Bool {
    return isNumberedTemp(local.name, 'tmp')
      || isNumberedTemp(local.name, '_g');
  }

  static function isNumberedTemp(name: String, prefix: String): Bool {
    if (name == prefix)
      return true;
    if (!StringTools.startsWith(name, prefix) || name.length == prefix.length)
      return false;
    for (index in prefix.length...name.length) {
      final code = name.charCodeAt(index);
      if (code < '0'.code || code > '9'.code)
        return false;
    }
    return true;
  }

  static function samePosition(first: Position, second: Position): Bool {
    final firstInfos = Context.getPosInfos(first);
    final secondInfos = Context.getPosInfos(second);
    return firstInfos.min >= 0 && secondInfos.min >= 0
      && firstInfos.file == secondInfos.file
      && firstInfos.min == secondInfos.min && firstInfos.max == secondInfos.max;
  }

  static function containsPosition(outer: Position, inner: Position): Bool {
    final outerInfos = Context.getPosInfos(outer);
    final innerInfos = Context.getPosInfos(inner);
    return outerInfos.min >= 0 && innerInfos.min >= 0
      && outerInfos.file == innerInfos.file
      && outerInfos.min <= innerInfos.min && innerInfos.max <= outerInfos.max;
  }

  static function unwrap(expression: TypedExpr): TypedExpr {
    return switch expression.expr {
      case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, null):
        unwrap(inner);
      default:
        expression;
    }
  }
}
#end

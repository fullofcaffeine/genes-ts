package genes.util;

import haxe.macro.Expr;
import haxe.macro.Type;
import haxe.macro.Context;
import genes.TypedModuleInventory;

using haxe.macro.TypeTools;
using haxe.macro.TypedExprTools;

/**
 * Typed generic application selected for one Haxe enum constructor call.
 *
 * The result belongs to the destination enum, not merely to payload inference.
 * Keeping the applied parameters and argument types together lets dependency
 * planning retain every type that TypeScript emission may spell explicitly.
 */
typedef EnumConstructorApplication = {
  final parameters: Array<Type>;
  final argumentTypes: Array<Type>;
}

/**
 * Per-module scan cursor and first-seen declaration offsets during one
 * generation. Stores only declaration names and integer offsets (no
 * compiler-owned typed objects).
 */
private typedef NamePrefix = {
  var next: Int;
  final earlier: Map<String, Int>;
}

class TypeUtil {
  /** Current request's compiler-owned runtime helper declarations. */
  public static var registerType(default, null): ModuleType;

  public static var bootType(default, null): ModuleType;

  /**
   * The answers of `baseTypeName` in one generation: Haxe module path, then
   * declaration name, then the name that Genes prints. `null` until the
   * generation of a request starts. After that generation the map stays
   * set, and nothing reads it for a later request: the next request that
   * installs Genes sets it to `null` first. See `startGenerationNames`.
   */
  static var generationBaseTypeNames: Null<Map<String, Map<String,
    String>>> = null;

  /**
   * Incremental prefix-scan state for `searchBaseTypeName` during one
   * generation, keyed by Haxe module path. Reset alongside
   * `generationBaseTypeNames` in `startGenerationNames` and
   * `refreshCompilerTypes`.
   */
  static var generationPrefixes: Null<Map<String, NamePrefix>> = null;

  /**
   * Refreshes helper declarations before the current request types user code.
   *
   * Why: Haxe's compiler server keeps macro statics alive. A helper
   * `ModuleType` retained from an earlier request can collide with the current
   * compiler module or feed a later dependency plan a stale declaration.
   *
   * What: the first `Generator.use()` in each request replaces both references
   * with declarations owned by that compilation. No consumer may read them
   * before this method.
   *
   * How: Haxe 4 permits the lookups at the generator initialization point.
   * Haxe 5 requires initialization macros to finish, so the same per-request
   * refresh runs from its request-local `onAfterInitMacros` callback. The
   * fields are mutable only to support this explicit lifecycle reset; they are
   * never keyed by names, positions, or generated output.
   */
  public static function refreshCompilerTypes(): Void {
    generationBaseTypeNames = null;
    generationPrefixes = null;
    #if (haxe_ver >= 5)
    Context.onAfterInitMacros(resolveCompilerTypes);
    #else
    resolveCompilerTypes();
    #end
  }

  static function resolveCompilerTypes(): Void {
    registerType = getModuleType('genes.Register');
    bootType = getModuleType('js.Boot');
  }

  public static function typeToModuleType(type: Type): ModuleType
    return switch type {
      case TEnum(r, _): TEnumDecl(r);
      case TInst(r, _): TClassDecl(r);
      case TType(r, _): TTypeDecl(r);
      case TAbstract(r, _): TAbstract(r);
      case _: null;
    }

  public static function typeToBaseType(type: Type): BaseType
    return switch type {
      case TEnum((_.get() : BaseType) => base, _): base;
      case TInst((_.get() : BaseType) => base, _): base;
      case TType((_.get() : BaseType) => base, _): base;
      case TAbstract((_.get() : BaseType) => base, _): base;
      case _: null;
    }

  public static function getModuleType(module: String)
    return typeToModuleType(Context.getType(module));

  public static function baseTypeFullName(type: BaseType) {
    return type.module + '.' + type.name;
  }

  public static function block(e: TypedExpr): TypedExpr
    return switch e.expr {
      case TBlock(_): e;
      case _: {expr: TBlock([e]), t: e.t, pos: e.pos}
    }

  public static function addObjectdeclParens(e: TypedExpr): TypedExpr {
    function loop(e: TypedExpr): TypedExpr
      return switch (e.expr) {
        case TCast(e1, null), TMeta(_, e1): loop(e1);
        case TObjectDecl(_): with(e, TParenthesis(e));
        case _: e;
      }
    return loop(e);
  }

  /**
   * Extracts the literal placeholder template from `js.Syntax.code`.
   *
   * Why: raw syntax is intentionally opaque to the Haxe typed AST, but a
   * printer still needs one conservative precedence fact when the expression
   * becomes the receiver of `.` or `[]`. Keeping extraction here gives the TS
   * and classic JS emitters the same answer instead of target-specific string
   * heuristics.
   *
   * What/How: unwrap only typed nodes with no independent runtime meaning
   * (metadata, implicit casts, and parentheses), then accept a literal template
   * with at least one placeholder argument. Calls such as
   * `js.Syntax.code("$global")` remain opaque special forms and return `null`.
   */
  public static function rawSyntaxCodeTemplate(e: TypedExpr): Null<String> {
    function unwrap(value: TypedExpr): TypedExpr
      return switch value.expr {
        case TMeta(_, inner) | TCast(inner, null) | TParenthesis(inner):
          unwrap(inner);
        default:
          value;
      }

    return switch unwrap(e).expr {
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, args) if (args.length > 1):
        switch args[0].expr {
          case TConst(TString(template)):
            template;
          default:
            null;
        }
      default:
        null;
    }
  }

  /**
   * Reports whether `field` carries Haxe's `@:selfCall` metadata, meaning the
   * field access compiles to its receiver expression directly without a
   * property read.
   */
  public static function isSelfCallField(field: FieldAccess): Bool {
    return switch field {
      case FInstance(_, _, _.get() => f) | FStatic(_, _.get() => f) |
        FAnon(_.get() => f):
        f.meta.has(':selfCall');
      case _:
        false;
    };
  }

  /**
   * Unwraps only typed AST nodes that emit no runtime syntax of their own.
   *
   * Explicit `TParenthesis` is intentionally preserved because it already emits
   * grouping parentheses around its inner expression. Single-expression blocks
   * (`TBlock([inner])`, produced when Haxe inlines a helper) and `@:selfCall`
   * field reads emit their inner/receiver expression directly without adding
   * grouping or a `.field` suffix, so precedence checks must inspect through
   * them.
   */
  static function unwrapInertRawSyntax(value: TypedExpr): TypedExpr
    return switch value.expr {
      case TMeta(_, inner) | TCast(inner, null) | TBlock([inner]):
        unwrapInertRawSyntax(inner);
      case TField(inner, f) if (isSelfCallField(f)):
        unwrapInertRawSyntax(inner);
      default:
        value;
    }

  static inline function isJsIdentifierStart(code: Int): Bool
    return (code >= 'A'.code && code <= 'Z'.code)
      || (code >= 'a'.code && code <= 'z'.code)
      || code == '_'.code
      || code == '$'.code;

  static inline function isJsIdentifierPart(code: Int): Bool
    return isJsIdentifierStart(code) || (code >= '0'.code && code <= '9'.code);

  static function isJsPrefixKeyword(ident: String): Bool
    return switch ident {
      case 'typeof' | 'void' | 'delete' | 'new' | 'await' | 'yield' |
        'return' | 'throw' | 'in' | 'instanceof' | 'case' | 'else':
        true;
      default:
        false;
    }

  /**
   * Returns true for a non-keyword dotted JS identifier path such as `this`,
   * `globalThis`, `Object.toString`, or `import.meta.url`.
   */
  static function isSimpleDottedIdentifier(text: String): Bool {
    if (text.length == 0)
      return false;
    var segmentStart = 0;
    var index = 0;
    while (index < text.length) {
      final code = StringTools.fastCodeAt(text, index);
      if (index == segmentStart) {
        if (!isJsIdentifierStart(code))
          return false;
      } else if (code == '.'.code) {
        if (segmentStart == 0 && isJsPrefixKeyword(text.substr(0, index)))
          return false;
        segmentStart = index + 1;
        if (segmentStart >= text.length)
          return false;
      } else if (!isJsIdentifierPart(code)) {
        return false;
      }
      index++;
    }
    return !(segmentStart == 0 && isJsPrefixKeyword(text));
  }

  /**
   * Returns true for one self-contained single- or double-quoted JS string
   * literal (e.g. `'four'`) without trailing operators or raw line breaks.
   */
  static function isSimpleStringLiteral(text: String): Bool {
    if (text.length < 2)
      return false;
    final quote = StringTools.fastCodeAt(text, 0);
    if ((quote != '\''.code && quote != '"'.code)
      || StringTools.fastCodeAt(text, text.length - 1) != quote)
      return false;
    var index = 1;
    while (index < text.length - 1) {
      final code = StringTools.fastCodeAt(text, index);
      if (code == '\\'.code) {
        if (index + 1 >= text.length - 1)
          return false;
        index += 2;
        continue;
      }
      if (code == quote || code == '\n'.code || code == '\r'.code)
        return false;
      index++;
    }
    return true;
  }

  /**
   * Returns true when `(` at `openIndex` balances cleanly and closes only at
   * the very last character of `text`.
   *
   * Templates containing `/` or backticks are declined conservatively to avoid
   * parsing JS regex literals, comments, or template strings.
   */
  static function closesOuterParenAtEnd(text: String, openIndex: Int): Bool {
    if (openIndex < 0
      || openIndex >= text.length
      || StringTools.fastCodeAt(text, openIndex) != '('.code
      || StringTools.fastCodeAt(text, text.length - 1) != ')'.code)
      return false;
    var depth = 0;
    var quote = 0;
    var index = openIndex;
    while (index < text.length) {
      final code = StringTools.fastCodeAt(text, index);
      if (quote != 0) {
        if (code == '\\'.code) {
          if (index + 1 >= text.length)
            return false;
          index += 2;
          continue;
        }
        if (code == quote)
          quote = 0;
        else if (code == '\n'.code || code == '\r'.code)
          return false;
        index++;
        continue;
      }
      if (code == '\''.code || code == '"'.code) {
        quote = code;
      } else if (code == '`'.code || code == '/'.code) {
        return false;
      } else if (code == '('.code) {
        depth++;
      } else if (code == ')'.code) {
        depth--;
        if (depth < 0)
          return false;
        if (depth == 0)
          return index == text.length - 1;
      }
      index++;
    }
    return false;
  }

  /**
   * Returns true for one self-contained parenthesized expression template such
   * as `({0})`, `({ length: 17 })`, or `(({0}) === undefined)` whose outer `(`
   * closes only at the very last character and wraps non-empty content.
   *
   * Why: an outer balanced `(...)` is already a JavaScript `PrimaryExpression`
   * (highest precedence), so wrapping it again creates redundant double
   * parentheses (for example turning classic `Undefinable.assumePresent()`'s
   * `({0})` identity into `((present))`). Compound templates such as
   * `({0}) + ({1})` or `(a) ? (b) : (c)` close before the end and return
   * `false`.
   */
  static function isParenthesizedTemplate(text: String): Bool {
    if (text.length < 3 || !closesOuterParenAtEnd(text, 0))
      return false;
    return StringTools.trim(text.substr(1, text.length - 2)).length > 0;
  }

  /**
   * Returns true for one non-keyword dotted call such as `Array.isArray({0})`
   * or `parseFloat({0})` whose outer `(` closes at the very last character.
   *
   * Templates containing `/` or backticks are declined conservatively to avoid
   * parsing JS regex literals, comments, or template strings.
   */
  static function isSimpleDottedCall(text: String): Bool {
    final openIndex = text.indexOf('(');
    if (openIndex <= 0)
      return false;
    if (!isSimpleDottedIdentifier(text.substr(0, openIndex)))
      return false;
    return closesOuterParenAtEnd(text, openIndex);
  }

  /**
   * Returns true for a single unary `typeof <atomic>` template such as
   * `typeof document`, `typeof globalThis.document`, `typeof({0})`, or
   * `typeof ({0})`.
   *
   * Why: JavaScript `typeof` binds tighter than every Haxe binary operator and
   * right-associates cleanly under prefix unary operators (`!typeof x`),
   * matching `js.Syntax.typeof(x)`. Compound templates such as `typeof a + b`
   * or `typeof x === "string"` are declined so operand grouping still protects
   * them, and receiver position never uses this exemption because member and
   * call access bind tighter than `typeof`.
   */
  static function isSimpleTypeofExpr(text: String, hasArgs: Bool): Bool {
    if (!StringTools.startsWith(text, 'typeof') || text.length <= 6)
      return false;
    final next = StringTools.fastCodeAt(text, 6);
    if (next == '('.code)
      return isParenthesizedTemplate(text.substr(6));
    if (next != ' '.code
      && next != '\t'.code
      && next != '\n'.code
      && next != '\r'.code)
      return false;
    final operand = StringTools.trim(text.substr(6));
    if (operand.length == 0)
      return false;
    if (hasArgs && operand == "{0}")
      return true;
    return isSimpleDottedIdentifier(operand)
      || isParenthesizedTemplate(operand)
      || isSimpleDottedCall(operand)
      || (!hasArgs && isSimpleStringLiteral(operand));
  }

  /**
   * Reports whether a literal raw-code template is already an atomic
   * expression that cannot be captured by the enclosing operator.
   *
   * Both receiver and operand positions exempt outer-parenthesized templates
   * (`({0})`, `({ length: 17 })`) because a balanced `(...)` is already a JS
   * primary expression. Receiver position (`forReceiver = true`) otherwise
   * keeps `main`'s conservative contract: placeholder templates (`hasArgs =
   * true`) keep wrapping unless they are the identity `{0}`, while
   * zero-argument templates exempt only `$global`, non-keyword dotted
   * identifiers, and plain string literals. Operand position
   * (`forReceiver = false`) also exempts simple non-keyword dotted calls such
   * as `Array.isArray({0})` and simple unary `typeof <atomic>` templates such
   * as `typeof document` so `!Array.isArray(a)` and `typeof document ==
   * "undefined"` stay idiomatic without over-parenthesizing.
   */
  static function isAtomicRawCodeTemplate(template: String, hasArgs: Bool,
      forReceiver: Bool): Bool {
    final trimmed = StringTools.trim(template);
    if (trimmed.length == 0)
      return false;
    if (!hasArgs && trimmed == "$global")
      return true;
    if (hasArgs && trimmed == "{0}")
      return true;
    if (isParenthesizedTemplate(trimmed))
      return true;
    if (forReceiver && hasArgs)
      return false;
    if (isSimpleDottedIdentifier(trimmed))
      return true;
    if (!hasArgs && isSimpleStringLiteral(trimmed))
      return true;
    if (!forReceiver && isSimpleDottedCall(trimmed))
      return true;
    if (!forReceiver && isSimpleTypeofExpr(trimmed, hasArgs))
      return true;
    return false;
  }

  static function rawTemplateExprNeedsParens(templateExpr: TypedExpr,
      hasArgs: Bool, forReceiver: Bool): Bool
    return switch templateExpr.expr {
      case TConst(TString(template)):
        !isAtomicRawCodeTemplate(template, hasArgs, forReceiver);
      default:
        false;
    }

  static function rawTemplateCallNeedsParens(args: Array<TypedExpr>,
      forReceiver: Bool): Bool {
    if (args.length == 0)
      return false;
    return switch args[0].expr {
      case TConst(TString(template)):
        final hasArgs = args.length > 1;
        if (hasArgs && StringTools.trim(template) == "{0}")
          forReceiver ? rawSyntaxReceiverNeedsParens(args[1]) : rawSyntaxOperandNeedsParens(args[1]); else
          !isAtomicRawCodeTemplate(template, hasArgs, forReceiver);
      default:
        false;
    }
  }

  /**
   * Reports whether a raw-syntax expression needs receiver parentheses before
   * member access (`.`), indexing (`[]`), or invocation (`()`).
   *
   * Why: member and call access binds tighter than prefix operators (`await`,
   * `typeof`, `delete`) and arbitrary raw templates (`3 + 4`, `{0} ?? null`).
   * For example, `js.Syntax.typeof(x).length` must emit `(typeof(x)).length`
   * rather than `typeof(x).length` (which evaluates `typeof (x.length)`).
   *
   * What/How: wraps native `await`, `js.Syntax.typeof`/`__typeof__`,
   * `js.Syntax.delete`, and any non-atomic `js.Syntax.code`,
   * `js.Syntax.plainCode`, or `__js__` call. Identity templates (`{0}`) defer
   * to their value argument; atomic identifiers, plain string literals, and
   * simple dotted calls stay unwrapped.
   */
  public static function rawSyntaxReceiverNeedsParens(e: TypedExpr): Bool {
    final unwrapped = unwrapInertRawSyntax(e);
    if (CompilerInternal.nativeAsyncAwaitValueCall(unwrapped) != null)
      return true;
    return switch unwrapped.expr {
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'},
            _.get() => {name: 'typeof' | 'delete'}))
      }, _):
        true;
      case TCall({expr: TIdent('__typeof__')}, _):
        true;
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, args) if (args.length >= 1):
        rawTemplateCallNeedsParens(args, true);
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'},
            _.get() => {name: 'plainCode'}))
      }, [templateExpr]):
        rawTemplateExprNeedsParens(templateExpr, false, true);
      case TCall({expr: TIdent('__js__')}, args) if (args.length >= 1):
        rawTemplateCallNeedsParens(args, true);
      default:
        false;
    }
  }

  /**
   * Reports whether a raw-syntax expression needs grouping parentheses when
   * used as an operand of a Haxe unary (`!`, `-`, `~`) or non-assignment binary
   * operator.
   *
   * Why: `2 * js.Syntax.code("3 + 4")` must emit `2 * (3 + 4)` (14) instead of
   * `2 * 3 + 4` (10), and `-js.Syntax.code("3 + 4")` must emit `-(3 + 4)` (-7).
   * Direct statement syntax and assignment/return initializers never call this
   * check, and unary intrinsics such as `js.Syntax.typeof(x)` already bind
   * tighter than every Haxe binary operator (`typeof(x) == "function"`).
   */
  public static function rawSyntaxOperandNeedsParens(e: TypedExpr): Bool {
    final unwrapped = unwrapInertRawSyntax(e);
    return switch unwrapped.expr {
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, args) if (args.length >= 1):
        rawTemplateCallNeedsParens(args, false);
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'},
            _.get() => {name: 'plainCode'}))
      }, [templateExpr]):
        rawTemplateExprNeedsParens(templateExpr, false, false);
      case TCall({expr: TIdent('__js__')}, args) if (args.length >= 1):
        rawTemplateCallNeedsParens(args, false);
      default:
        false;
    }
  }

  static function unwrapTransparentGrouping(value: TypedExpr): TypedExpr
    return switch value.expr {
      case TMeta(_, inner) | TCast(inner, null) | TBlock([inner]):
        unwrapTransparentGrouping(inner);
      default:
        value;
    }

  static function unparenthesizedRawSyntaxCodeTemplate(value: TypedExpr,
      requirePlaceholderArgs: Bool): Null<String> {
    return switch value.expr {
      case TCall({
        expr: TField(_, FStatic(clRef, fieldRef))
      },
        args)
        if (fieldRef.toString() == 'code'
          && (requirePlaceholderArgs ? args.length > 1 : args.length > 0)
          && clRef.get().module == 'js.Syntax'):
        switch args[0].expr {
          case TConst(TString(template)):
            template;
          default:
            null;
        }
      default:
        null;
    }
  }

  /**
   * Reports whether an expression emits an unparenthesized `??` operation.
   *
   * Why: Haxe treats helpers such as `Undefinable<T>.orNull()` and inlined
   * null-coalescing helpers as one typed value, while JavaScript lowers them to
   * `{0} ?? null` or `a ?? b`. Because `??` has lower precedence than `+`,
   * equality, relational, arithmetic, bitwise, and unary operators, and cannot
   * be mixed unparenthesized with `&&` or `||` (`TS5076`), printing it directly
   * as an operand changes runtime meaning (`"value:" + value ?? null`,
   * `a ?? null == true`) or produces invalid JavaScript/TypeScript.
   *
   * What/How: unwrap only transparent nodes that emit no parentheses (`TMeta`,
   * untyped `TCast`, single-expression `TBlock`). Explicit `TParenthesis` nodes
   * already emit parentheses and return `false` to avoid redundant nesting.
   * Recognize Haxe `OpNullCoal` and literal `js.Syntax.code` templates
   * containing `??`. Both output profiles share this helper.
   */
  public static function nullishOperandNeedsParens(e: TypedExpr): Bool {
    final unwrapped = unwrapTransparentGrouping(e);
    return switch unwrapped.expr {
      #if (haxe_ver >= 4.3)
      case TBinop(OpNullCoal, _, _):
        true;
      #end
      default: final template = unparenthesizedRawSyntaxCodeTemplate(unwrapped,
          false); template != null && template.indexOf('??') != -1;
    }
  }

  /**
   * Reports whether `e` needs grouping as an operand of binary operator `op`.
   *
   * Assignment (`=`, `+=`, ...) has lower precedence than `??`, and `??` is
   * associative with itself; every other emitted binary operator either binds
   * tighter than `??` or forbids unparenthesized mixing (`&&`, `||`).
   */
  public static function binopOperandNeedsNullishParens(op: Binop,
      e: TypedExpr): Bool {
    return switch op {
      case OpAssign | OpAssignOp(_):
        false;
      #if (haxe_ver >= 4.3)
      case OpNullCoal:
        false;
      #end
      default:
        nullishOperandNeedsParens(e);
    }
  }

  /**
   * Reports whether `e` needs grouping as the operand of unary operator `op`.
   *
   * Prefix and postfix unary operators bind tighter than `??` (for example
   * `!value ?? null` parses as `(!value) ?? null`). Spread (`...`) accepts an
   * assignment expression and needs no extra parentheses.
   */
  public static function unopOperandNeedsNullishParens(op: Unop,
      e: TypedExpr): Bool {
    return switch op {
      #if (haxe_ver >= 4.2)
      case OpSpread:
        false;
      #end
      default:
        nullishOperandNeedsParens(e);
    }
  }

  /**
   * Reports whether `e` must be grouped before an emitter-inserted `??`.
   *
   * Why: when Genes normalizes a nullable `@:ts.optional` property initializer
   * with `(<expr> ?? undefined)`, JavaScript parses `cond ? a : b ?? undefined`
   * as `cond ? a : (b ?? undefined)` (`TS2869` when `b` is non-null, and wrong
   * runtime `null` when `a` is null) and rejects `a && b ?? undefined`
   * (`TS5076`).
   *
   * What/How: unwrap only transparent non-parenthesizing wrappers, then return
   * `true` for conditionals (`TIf`), logical `&&`/`||`, assignments, and
   * non-identity raw syntax templates. Already-parenthesized expressions return
   * `false`.
   */
  public static function coalesceLeftOperandNeedsParens(e: TypedExpr): Bool {
    final unwrapped = unwrapTransparentGrouping(e);
    return switch unwrapped.expr {
      case TIf(_, _, _):
        true;
      case TBinop(OpBoolAnd | OpBoolOr | OpAssign | OpAssignOp(_), _, _):
        true;
      default: final template = unparenthesizedRawSyntaxCodeTemplate(unwrapped,
          false); template != null && StringTools.trim(template) != '{0}';
    }
  }

  /** Returns whether an expression is a null literal after inert wrappers. */
  public static function isNullConstant(e: TypedExpr): Bool {
    return switch e.expr {
      case TMeta(_, inner) | TCast(inner, null) | TParenthesis(inner):
        isNullConstant(inner);
      case TConst(TNull):
        true;
      default:
        false;
    }
  }

  /** Whether a Haxe JS type is one of Promise.resolve's thenable overloads. */
  public static function isJsPromiseThenableType(t: Type): Bool {
    return switch t {
      case TAbstract(ref, [left, right])
        if (ref.toString() == 'haxe.extern.EitherType'): isJsPromiseThenableType(left) || isJsPromiseThenableType(right);
      case TAbstract(ref, _):
        final path = ref.toString();
        if (path == 'js.lib.Thenable') true else if (StringTools.endsWith(path,
          '.Thenable')) {
          final ab = ref.get();
          ab.pack.length == 2
          && ab.pack[0] == 'js'
          && ab.pack[1] == 'lib'
          && ab.name == 'Thenable';
        } else false;
      case TType(ref, _):
        final path = ref.toString();
        if (path == 'js.lib.ThenableStruct') true else {
          final def = ref.get();
          if (def.pack.length == 2
            && def.pack[0] == 'js'
            && def.pack[1] == 'lib'
            && def.name == 'ThenableStruct')
            true
          else
            isJsPromiseThenableType(Context.follow(t));
        }
      case TMono(tref): final inner = tref.get(); inner != null && isJsPromiseThenableType(inner);
      default:
        false;
    }
  }

  /** Whether an exact typed callee is the native `Promise.resolve` method. */
  public static function isJsPromiseResolveCallee(callee: TypedExpr): Bool {
    return switch unwrapTransparent(callee).expr {
      case TField(_, f = FStatic(clRef, fieldRef))
        if (fieldRef.toString() == 'resolve'):
        final path = clRef.toString();
        if (path != 'Promise' && path != 'js.lib.Promise'
          && !StringTools.endsWith(path, '.Promise')) false else {
          final cl = clRef.get();
          (cl.module == 'js.lib.Promise'
            || (cl.pack.join('.') == 'js.lib' && cl.name == 'Promise')) && fieldName(f) == 'resolve'
            ;
        }
      default:
        false;
    }
  }

  /** Returns the resolved value type `T` when `t` is `js.lib.Promise<T>`. */
  public static function jsPromiseValueType(t: Type): Null<Type> {
    return switch Context.follow(t) {
      case TInst(clRef, [valueType]):
        final path = clRef.toString();
        if (path != 'Promise' && path != 'js.lib.Promise'
          && !StringTools.endsWith(path, '.Promise')) null else {
          final cl = clRef.get();
          (cl.module == 'js.lib.Promise'
            || (cl.pack.join('.') == 'js.lib' && cl.name == 'Promise')) ? valueType : null;
        }
      default:
        null;
    }
  }

  /** Whether a Haxe type is the nullable or direct `Int`/`Float` domain. */
  public static function isHaxeNumberLike(t: Type): Bool {
    return
      switch Context.followWithAbstracts(genes.NullishContract.stripHaxeNull(t)) {
      case TAbstract(ref, _): final path = ref.toString(); path == 'Int' || path == 'Float';
      default:
        false;
    }
  }

  /**
   * Whether a Haxe type is nullable and sits in the `Int`/`Float` domain.
   *
   * Strict TypeScript rejects `number | null` in arithmetic, bitwise, and
   * relational operators where Haxe/JavaScript coerces `null` numerically.
   */
  public static function isNullableHaxeNumber(t: Type): Bool {
    return genes.NullishContract.forType(t).haxeAllowsNull
      && isHaxeNumberLike(t);
  }

  /**
   * Whether a binary operator treats nullable `Int`/`Float` operands as
   * numeric under JavaScript semantics while strict TypeScript rejects `null`.
   *
   * `OpAdd` is included only when the binary expression's own Haxe result is
   * numeric (`Int`/`Float`), leaving string concatenation (`"" + nullableInt`)
   * untouched.
   */
  public static function isNumericCoercingBinop(op: haxe.macro.Expr.Binop,
      resultType: Type): Bool {
    return switch op {
      case OpGt | OpGte | OpLt | OpLte | OpSub | OpMult | OpDiv | OpMod |
        OpShl | OpShr | OpUShr | OpAnd | OpOr | OpXor:
        true;
      case OpAdd:
        isHaxeNumberLike(resultType);
      default:
        false;
    };
  }

  /**
   * Whether a unary operator requires a non-null `number` operand in strict
   * TypeScript while Haxe/JavaScript coerces `null` numerically.
   */
  public static function isNumericCoercingUnop(op: haxe.macro.Expr.Unop,
      postFix: Bool): Bool {
    return !postFix && switch op {
      case OpNeg | OpNegBits:
        true;
      default:
        false;
    };
  }

  /**
   * Unwraps transparent parentheses/metadata around an assignment target to
   * return the underlying plain nullable numeric local, or `null`.
   */
  public static function unwrapSimpleNullableNumericLocal(expression: TypedExpr): Null<TypedExpr> {
    return switch expression.expr {
      case TParenthesis(inner) | TMeta(_, inner):
        unwrapSimpleNullableNumericLocal(inner);
      case TLocal(_) if (isNullableHaxeNumber(expression.t)):
        expression;
      default:
        null;
    };
  }

  /**
   * Whether an assignment target is a plain nullable numeric local (possibly
   * wrapped in transparent parentheses or metadata) that can be expanded from
   * `x op= y` or `++x`/`x++` without duplicating side effects.
   */
  public static function isSimpleNullableNumericLocal(expression: TypedExpr): Bool {
    return unwrapSimpleNullableNumericLocal(expression) != null;
  }

  /**
   * Resolves the destination-driven generic application of an enum constructor.
   *
   * Why: Haxe may infer enum parameters from the destination rather than from
   * constructor payloads. TypeScript sometimes needs those parameters and the
   * resulting payload types written explicitly. If only the emitter computes
   * them, an inserted annotation can name a type that dependency planning did
   * not retain.
   *
   * What: for an exact typed `FEnum` callee and matching expected enum type,
   * returns the destination parameters plus the constructor argument types
   * after applying them. Nullable/typedef shells around the destination are
   * transparent; unrelated enum types return `null`.
   *
   * How: both `DependencyPlanBuilder` and `TsModuleEmitter` call this helper on
   * the same compiler-owned expressions. The planner collects the returned
   * types before writers open, while the emitter owns only their TS spelling.
   */
  public static function enumConstructorApplication(callee: TypedExpr,
      expected: Null<Type>): Null<EnumConstructorApplication> {
    if (expected == null)
      return null;
    final enumRef = switch unwrapTransparent(callee).expr {
      case TField(_, FEnum(ref, _)): ref;
      default: return null;
    };
    final enumPath = enumRef.toString();
    function find(type: Type): Null<Array<Type>>
      return switch type {
        case TEnum(ref, params)
          if (ref == enumRef
            || (ref.toString() == enumPath
              && ref.get().module == enumRef.get().module
              && ref.get().name == enumRef.get().name)):
          params;
        case TAbstract(ref, [inner]) if (ref.toString() == "Null"):
          find(inner);
        case TType(ref, [inner]) if (ref.toString() == "Null"):
          find(inner);
        case TType(_, _):
          find(Context.follow(type));
        case TLazy(resolve):
          find(resolve());
        default:
          null;
      };
    final parameters = find(expected);
    if (parameters == null)
      return null;
    final argumentTypes = switch unwrapTransparent(callee).expr {
      case TField(_, FEnum(owner, field)):
        final enumType = owner.get();
        final declaredField = enumType.constructs.get(field.name);
        final applied = declaredField.type.applyTypeParameters(enumType.params,
          parameters);
        switch applied {
          case TFun(args, _): [for (arg in args) arg.t];
          default: [];
        }
      default:
        [];
    };
    return {parameters: parameters, argumentTypes: argumentTypes};
  }

  static function unwrapTransparent(expression: TypedExpr): TypedExpr {
    return switch expression.expr {
      case TMeta(_, inner) | TCast(inner, null) | TParenthesis(inner):
        unwrapTransparent(inner);
      default:
        expression;
    }
  }

  /**
   * Returns the runtime/member name requested by `@:native`.
   *
   * Why: Haxe code often needs a legal Haxe identifier for a field whose
   * JavaScript shape uses a reserved word or external API spelling, for example
   * `@:native("function") final fn:...`. The Haxe name must stay available for
   * typechecking, but emitted JS/TS must use the native property name.
   *
   * What/How: only the literal-string metadata form is considered here. Other
   * metadata shapes are ignored so diagnostics can remain centralized in a
   * future metadata validation pass rather than scattered through emitters.
   */
  public static function nativeName(meta: Null<MetaAccess>): Null<String> {
    if (meta == null || !meta.has(':native'))
      return null;
    return switch meta.extract(':native') {
      case [{params: [{expr: EConst(CString(name))}]}]:
        name;
      default:
        null;
    }
  }

  /** Returns one exact literal-string metadata argument. */
  public static function stringMetadata(meta: Null<MetaAccess>,
      name: String): Null<String> {
    if (meta == null || !meta.has(name))
      return null;
    return switch meta.extract(name) {
      case [{params: [{expr: EConst(CString(value))}]}]: value;
      default: null;
    }
  }

  /** Returns an exact host-authored TypeScript projection, when declared. */
  public static function explicitTypeProjection(type: Type): Null<String> {
    return switch type {
      case TInst(_.get().meta => meta, _) | TAbstract(_.get().meta => meta, _):
        stringMetadata(meta, ':ts.type') ?? stringMetadata(meta, ':genes.type');
      case TLazy(resolve):
        explicitTypeProjection(resolve());
      case TMono(reference) if (reference.get() != null):
        explicitTypeProjection(reference.get());
      default:
        null;
    }
  }

  public static function classFieldName(field: ClassField): String {
    final native = nativeName(field.meta);
    return native != null ? native : field.name;
  }

  /**
   * Finds an anonymous-object field visible through the destination type.
   *
   * Why: codegen often sees object literals through a destination type rather
   * than through the literal's own inferred type. Typedefs and Haxe abstracts
   * over anonymous records can carry field metadata such as `@:native` or
   * `genes.ts.Undefinable<T>` contracts that the literal expression no longer
   * exposes on its own.
   *
   * How: `followWithAbstracts` peels typedefs and abstract wrappers until an
   * anonymous record is found. This is contextual metadata lookup only; it does
   * not change the Haxe type or force arbitrary abstract conversions.
   */
  public static function anonymousField(type: Type,
      name: String): Null<ClassField> {
    final eitherField = anonymousEitherField(type, name);
    if (eitherField != null)
      return eitherField;

    return switch Context.followWithAbstracts(type) {
      case TAnonymous(_.get() => anon):
        var found: Null<ClassField> = null;
        for (field in anon.fields)
          if (field.name == name) {
            found = field;
            break;
          }
        found;
      case TLazy(f):
        anonymousField(f(), name);
      default:
        null;
    }
  }

  /**
   * Finds object-field metadata through a `haxe.extern.EitherType` or
   * `@:genes.jsxUnion` arm.
   *
   * Why: Haxe uses `EitherType<A, B>` and `@:genes.jsxUnion` abstracts such as
   * `genes.react.OneOf3<A, B, C>` for TypeScript-style unions at JS
   * boundaries. When an object literal is assigned to an object arm, the
   * literal itself may not carry typedef field metadata such as
   * `@:native("function")`, while the union destination still does through one
   * of its parameters.
   *
   * What/How: peel outer `Null<...>` wrappers and inspect each union parameter
   * before `followWithAbstracts` erases the abstract to `Dynamic`. The first
   * arm that exposes the requested anonymous field supplies the contextual
   * metadata. This is metadata lookup only; it does not choose a runtime union
   * representation or add casts.
   */
  static function anonymousEitherField(type: Type,
      name: String): Null<ClassField> {
    return switch type {
      case TAbstract(_.get() => {pack: [], name: 'Null'}, [inner]) |
        TType(_.get() => {pack: [], name: 'Null'}, [inner]):
        anonymousEitherField(inner, name);
      case TAbstract(_.get() => declaration, params)
        if ((declaration.module == 'haxe.extern.EitherType'
          && declaration.name == 'EitherType')
          || declaration.meta.has(':genes.jsxUnion')):
        for (param in params) {
          final field = anonymousField(param, name);
          if (field != null)
            return field;
        }
        null;
      case TType(_, _):
        anonymousEitherField(Context.follow(type), name);
      case TLazy(f):
        anonymousEitherField(f(), name);
      default:
        null;
    }
  }

  public static function anonymousFieldType(type: Type,
      name: String): Null<Type> {
    final field = anonymousField(type, name);
    return field == null ? null : field.type;
  }

  public static function anonymousFieldName(type: Type, name: String): String {
    final field = anonymousField(type, name);
    return field == null ? name : classFieldName(field);
  }

  /**
   * Returns the element type of an array-like destination type.
   *
   * Why: object literals nested inside `Array<T>` need the same destination
   * metadata as direct returns or assignments. Without threading the element
   * type into each array entry, anonymous-field metadata such as `@:native`
   * can be lost before the object literal is emitted.
   */
  public static function arrayElementType(type: Null<Type>): Null<Type> {
    if (type == null)
      return null;
    return switch Context.followWithAbstracts(type) {
      case TInst(_.get() => {pack: [], name: 'Array'}, [element]):
        element;
      case TLazy(f):
        arrayElementType(f());
      default:
        null;
    }
  }

  public static function fieldName(f: FieldAccess): String
    return switch f {
      case FAnon(f), FInstance(_, _, f), FStatic(_, f), FClosure(_, f):
        classFieldName(f.get());
      case FEnum(_, f): f.name;
      case FDynamic(n): n;
    }

  /**
   * Reports a call to Haxe's built-in `Array.shift` or `Array.pop`.
   *
   * Why: an empty JavaScript array returns `undefined` from these two methods,
   * while Haxe types the result as `Null<T>`. Genes' strict-TypeScript profile
   * represents that built-in absence as `null`, but a user class is free to
   * define an unrelated method with the same name—even one that returns
   * `Void`.
   *
   * For example, this Haxe uses a user method only for its side effect, then
   * uses the built-in Array result as a nullable value:
   *
   * ```haxe
   * cursor.shift(); // Cursor.shift():Void
   * final removed:Null<String> = values.shift(); // values:Array<String>
   * ```
   *
   * A name-only rule used to produce invalid TypeScript because `void` is not
   * a value on which `??` can operate:
   *
   * ```ts
   * (cursor.shift() ?? null); // wrong: TS1345
   * ```
   *
   * The typed owner check produces:
   *
   * ```ts
   * cursor.shift();
   * const removed: string | null = (values.shift() ?? null);
   * ```
   *
   * Classic JavaScript needs no strict-null type projection, so both calls
   * retain their ordinary runtime form:
   *
   * ```js
   * cursor.shift();
   * const removed = values.shift();
   * ```
   *
   * What/How: consult the typed field owner recorded by the Haxe compiler and
   * accept only the root-package `Array` class from the canonical `Array`
   * module, with no call arguments. Checking only the package and class name
   * is still insufficient: a root module such as `Cursor.hx` can declare its
   * own secondary class named `Array`. Its typed owner has an empty package and
   * the name `Array`, but its module is `Cursor`, not the built-in module
   * `Array`. Requiring all three identities prevents both that false positive
   * and the simpler `cursor.shift():Void` rewrite.
   */
  public static function isNativeArrayRemovalCall(expression: TypedExpr): Bool {
    return switch expression.expr {
      case TCall({expr: TField(_, access)}, []):
        switch access {
          case FInstance(owner, _, field):
            final fn = field.toString();
            (fn == 'shift' || fn == 'pop')
            && owner.toString() == 'Array'
            && isNativeArray(owner.get())
            && isArrayRemovalField(field.get());
          case FClosure({c: owner}, field):
            final fn = field.toString();
            (fn == 'shift' || fn == 'pop')
            && owner.toString() == 'Array'
            && isNativeArray(owner.get())
            && isArrayRemovalField(field.get());
          default:
            false;
        }
      default:
        false;
    }
  }

  static inline function isNativeArray(owner: ClassType): Bool {
    return owner.pack.length == 0 && owner.module == 'Array'
      && owner.name == 'Array';
  }

  static inline function isArrayRemovalField(field: ClassField): Bool {
    return field.name == 'shift' || field.name == 'pop';
  }

  // https://github.com/HaxeFoundation/haxe/blob/682b8e3407cf04bb0b81275d6543cc9c45e00e89/src/generators/genjs.ml#L251
  static function isDynamicType(type: Type): Bool {
    return switch Context.followWithAbstracts(type) {
      case TInst(_.get() => {name: 'Array', pack: []}, _) |
        TInst(_.get() => {kind: KTypeParameter(_)}, _) | TAnonymous(_) |
        TDynamic(_) | TMono(_):
        true;
      case _:
        false;
    }
  }

  public static function isDynamicIterator(x: TypedExpr): Bool
    return isDynamicType(x.t);

  public static function posInfo(fields: Array<{name: String, expr: TypedExpr}>)
    return switch [fields[0], fields[1]] {
      case [
        {name: 'fileName', expr: {expr: TConst(TString(file))}},
        {name: 'lineNumber', expr: {expr: TConst(TInt(line))}}
      ]:
        {file: file, line: line}
      case _: null;
    }

  public static function with(e: TypedExpr, ?edef: TypedExprDef, ?t: Type) {
    return {
      expr: edef == null ? e.expr : edef,
      pos: e.pos,
      t: t == null ? e.t : t
    }
  }

  public static function isRest(type: Type) {
    return switch type {
      case TType(ref, _): final path = ref.toString(); path == 'haxe.extern.Rest' || (StringTools.endsWith(path,
          '.Rest')
          && ref.get().module == 'haxe.extern.Rest'
          && ref.get().name == 'Rest');
      case TAbstract(ref, _): final path = ref.toString(); path == 'haxe.Rest' || (StringTools.endsWith(path,
          '.Rest')
          && ref.get().module == 'haxe.Rest' && ref.get().name == 'Rest');
      default:
        false;
    }
  }

  /**
   * Returns the final parameter position that TypeScript callers must supply.
   *
   * Haxe marks a rest parameter as non-optional in the typed function shape,
   * but a rest parameter accepts zero values. It therefore cannot make an
   * earlier optional parameter required in the emitted TypeScript signature.
   */
  public static function lastRequiredParameterIndex(arguments: Array<{
    opt: Bool,
    t: Type
  }>): Int {
    var lastRequired = -1;
    for (index in 0...arguments.length) {
      final argument = arguments[index];
      if (!argument.opt && !isRest(argument.t))
        lastRequired = index;
    }
    return lastRequired;
  }

  public static function moduleTypeModule(module: ModuleType) {
    return switch module {
      case TClassDecl(_.get() => {module: module}): module;
      case TEnumDecl(_.get() => {module: module}): module;
      case TTypeDecl(_.get() => {module: module}): module;
      default: '';
    }
  }

  public static function moduleTypeName(module: ModuleType) {
    return switch module {
      case TClassDecl(_.get() => cl): className(cl);
      case TEnumDecl(_.get() => {name: name}): name;
      case TTypeDecl(_.get() => {name: name}): name;
      default: '';
    }
  }

  /**
   * Finds the exact class shape represented by a shared Haxe `BaseType`.
   *
   * Why: classes, enums, typedefs, and abstracts all expose `BaseType`, but
   * class-only fields such as `kind` and `statics` are not safe to read from
   * that shared surface. Older code checked the runtime object with reflection
   * and then cast it, even though Haxe already owns the typed declaration.
   *
   * What: ordinary classes return their `ClassType`. An abstract returns its
   * generated implementation class when one exists; this is the class that
   * owns enum-abstract constants and methods in the typed expression tree.
   * Other declaration kinds return `null`.
   *
   * How: the lookup compares the full module and declaration names in Haxe's
   * module inventory. It also compares an abstract's implementation name, so
   * callers work whether the compiler supplied the authored abstract base or
   * its generated implementation base. No source position or object-shape
   * guess becomes type identity.
   */
  public static function classTypeForBase(base: BaseType): Null<ClassType> {
    function sameDeclaration(candidate: BaseType): Bool {
      return candidate.module == base.module && candidate.name == base.name;
    }

    for (candidate in TypedModuleInventory.moduleTypes(base.module)) {
      switch candidate {
        case TInst(ref, _):
          final cl = ref.get();
          if (sameDeclaration(cl))
            return cl;
        case TAbstract(ref, _):
          final abstractType = ref.get();
          final implementation = abstractType.impl;
          if (implementation != null) {
            final cl = implementation.get();
            if (sameDeclaration(abstractType) || sameDeclaration(cl))
              return cl;
          }
        default:
      }
    }
    return null;
  }

  /**
   * Returns the source-level name that Genes should print for a `BaseType`.
   *
   * Why: an extern abstract and its compiler-generated implementation class
   * are related, but they are not interchangeable here. The authored abstract
   * keeps its own name; only a real class or implementation-class value needs
   * `className`'s special handling.
   *
   * How: Haxe's typed module inventory tells us which declaration owns the
   * shared `BaseType`. We check authored declarations first, then accept an
   * implementation-class name only when the supplied base actually names that
   * class. This preserves the old output without reflection or a cast.
   *
   * Cost: the search reads every declaration of the module with `ref.get()`,
   * about 10 microseconds each, and dependency planning asks for the same few
   * declarations again and again. On one application with 1,100 modules this
   * was 110,000 calls and about 3 seconds in each generation. During
   * generation the answer for one module and one name cannot change, so
   * `startGenerationNames` lets this function keep each answer. Before
   * generation the function searches on every call, as before.
   */
  public static function baseTypeName(base: BaseType): String {
    final answers = generationBaseTypeNames;
    if (answers == null)
      return searchBaseTypeName(base);
    final module = base.module;
    var ofModule = answers.get(module);
    if (ofModule == null) {
      ofModule = new Map();
      answers.set(module, ofModule);
    }
    final name = base.name;
    final known = ofModule.get(name);
    if (known != null)
      return known;
    final found = searchBaseTypeName(base);
    ofModule.set(name, found);
    return found;
  }

  /**
   * Lets `baseTypeName` keep its answers until the end of this generation.
   *
   * Why it is safe only from here: before generation, Haxe still changes
   * declarations. Example: its filter step renames a class that has
   * `@:native("a.B")` to `B`, after the `onAfterTyping` callbacks and before
   * generation. An answer kept across that step could name the old
   * declaration. When the generator callback starts, typing and all filters
   * are complete. Genes changes no declaration name, kind, or `@:native`
   * metadata during generation, and the declaration list of a module is
   * fixed. The answer is then a function of the module path and the name
   * only, and these two texts are the key. After the rename two classes of
   * one module can have the same name (two `@:native("Lib")` classes). The
   * search compares only the module and the name, so it already gives both
   * the same answer, and the kept answer is that answer.
   *
   * Lifetime: `Generator.generateTransactional` calls this at its start, so
   * a new empty map starts each generation. When a pass with stored edges
   * (Stage 3, slice S2) leaves the recorded path, the live pass after it
   * calls this again, so that pass searches each name again and records the
   * same witnesses as a generation without the first pass. The map then
   * stays set until the next request that installs Genes: its first
   * `Generator.use()` calls `refreshCompilerTypes`, which sets the map to
   * `null`, also when the earlier generation failed. A request that does
   * not install Genes does not run this code. The map holds text only, no
   * compiler-owned value.
   */
  public static function startGenerationNames(): Void {
    generationBaseTypeNames = new Map();
    generationPrefixes = new Map();
  }

  /**
   * Returns the per-module scan prefix when `entries` is the exact fixed array
   * owned by the current `TypedModuleInventory` during generation; returns
   * `null` for single-declaration modules, pre-generation lookups, or Haxe
   * fallback arrays so those always scan from index 0.
   */
  static function namePrefix(module: String,
      entries: Array<Type>): Null<NamePrefix> {
    final prefixes = generationPrefixes;
    if (generationBaseTypeNames == null || prefixes == null
      || entries.length < 2)
      return null;
    final inventory = TypedModuleInventory.allModules();
    if (inventory == null || inventory.get(module) != entries)
      return null;
    final prior = prefixes.get(module);
    if (prior != null)
      return prior;
    final prefix: NamePrefix = {next: 0, earlier: new Map()};
    prefixes.set(module, prefix);
    return prefix;
  }

  /**
   * Does the search that `baseTypeName` documents while avoiding quadratic
   * rescans of large modules during generation (`genes-f8vc.14.9`).
   *
   * Reads `TypedModuleInventory.moduleTypes(base.module)` on every uncached
   * lookup so the asking module still records its module dependency witness.
   * Reuses only first-seen direct declaration offsets on the current
   * inventory's fixed array, preserving first-match ordering for `@:native`
   * collisions and keeping the original abstract-implementation fallback last.
   */
  static function searchBaseTypeName(base: BaseType): String {
    final moduleTypes = TypedModuleInventory.moduleTypes(base.module);
    final prefix = namePrefix(base.module, moduleTypes);
    final earlier = prefix == null ? null : prefix.earlier.get(base.name);
    final start = earlier != null ? earlier : (prefix == null ? 0 : prefix.next);
    inline function remember(entry: BaseType, position: Int): Void {
      if (prefix != null && entry.module == base.module
        && !prefix.earlier.exists(entry.name))
        prefix.earlier.set(entry.name, position);
    }

    for (position in start...moduleTypes.length) {
      final candidate = moduleTypes[position];
      if (prefix != null && position == prefix.next)
        prefix.next++;
      switch candidate {
        case TInst(ref, _):
          final cl = ref.get();
          remember(cl, position);
          if (cl.module == base.module && cl.name == base.name)
            return className(cl);
        case TEnum(ref, _):
          final en = ref.get();
          remember(en, position);
          if (en.module == base.module && en.name == base.name)
            return en.name;
        case TType(ref, _):
          final typedefType = ref.get();
          remember(typedefType, position);
          if (typedefType.module == base.module
            && typedefType.name == base.name)
            return typedefType.name;
        case TAbstract(ref, _):
          final abstractType = ref.get();
          remember(abstractType, position);
          if (abstractType.module == base.module
            && abstractType.name == base.name)
            return abstractType.name;
        default:
      }
    }

    for (candidate in moduleTypes) {
      switch candidate {
        case TAbstract(ref, _):
          final implementation = ref.get().impl;
          if (implementation != null) {
            final cl = implementation.get();
            if (cl.module == base.module && cl.name == base.name)
              return className(cl);
          }
        default:
      }
    }

    return base.name;
  }

  public static function typeName(module: Type) {
    return switch module {
      case TInst(_.get() => cl, _): className(cl);
      default: typeToBaseType(module).name;
    }
  }

  public static function className(cl: ClassType) {
    return switch cl {
      case {kind: KAbstractImpl(_.get() => a), meta: meta}
        if (!meta.has(':native')):
        a.name;
      default: cl.name;
    }
  }

  public static function typesInExpr(e: TypedExpr): Array<ModuleType> {
    return switch e {
      case null: [];
      case {
        expr: TCall(call = {
          expr: TField(_,
            FStatic(_.get() => {module: 'genes.Genes'},
              _.get() => {name: 'ignore'}))
        }, [{expr: TArrayDecl(texprs)}, func])
      }:
        final names = [
          for (texpr in texprs)
            switch texpr {
              case {expr: TConst(TString(name))}:
                name;
              case _:
                continue; // TODO: should error
            }
        ];
        typesInExpr(call).concat(typesInExpr(func).filter(type -> {
          return switch type {
            case TClassDecl(TInst(_, []).toString() => name) |
              TEnumDecl(TEnum(_, []).toString() => name):
              names.indexOf(name) < 0;
            default: true;
          }
        }));
      case {expr: TTypeExpr(t)}:
        [t];
      case {expr: TNew(c, _, el)}:
        var res = [TClassDecl(c)];
        for (e in el)
          res = res.concat(typesInExpr(e));
        res;
      case {expr: TCast(e, null)}:
        typesInExpr(e);
      case {expr: TCast(e, t)}:
        typesInExpr(e)
          .concat([t, bootType]); // include js.Boot for js.Boot.__cast()
      case e:
        var res = [];
        e.iter(e -> {
          res = res.concat(typesInExpr(e));
        });
        res;
    }
  }
}

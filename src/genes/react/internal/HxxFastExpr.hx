package genes.react.internal;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;

/**
 * Builds Haxe AST nodes directly for common simple HXX expressions and
 * component tag paths without invoking `Context.parseInlineString`.
 *
 * Why: Haxe 4.3.7's `Context.parseInlineString(source, pos)` pads `source`
 * with `pos.min` leading spaces before lexing, making every inline parse in
 * large HXX modules O(offset) in both CPU and OCaml GC allocation. Avoiding
 * inline-parser round-trips for common simple expressions removes most of
 * those O(offset) parses while keeping identical ASTs and source ranges.
 *
 * What: handles single identifiers (including `true`, `false`, `null`, and
 * `this`), dotted identifier chains (`a.b.c`, `this.props.value`), unary `!`
 * on identifier paths (`!flag`, `!props.disabled`), signed/unsigned integer
 * and decimal float literals, unescaped string literals without interpolation,
 * and flat calls whose callee is an identifier path and whose arguments are
 * simple non-call atoms (`fn()`, `obj.fn(a, b.c, "x", 1)`). Any other syntax
 * returns `null` so the caller falls back to `Context.parseInlineString`.
 *
 * How: every constructed expression carries the exact AST constructor and
 * byte range (`min`..`max`) that Haxe's inline parser produces for `source`
 * starting at `startOffset` in `file`, with `position` covering the complete
 * span. Callers must still fall back to `Context.parseInlineString` whenever
 * an editor cursor lies inside `position` so Haxe's parser can attach its own
 * `EDisplay` completion markers.
 */
class HxxFastExpr {
  /**
   * Attempts to construct an AST expression for a simple authored `{expr}`
   * without calling `Context.parseInlineString`.
   *
   * Returns `null` for any syntax outside the verified fast-path subset
   * (nested calls, operators other than `!` on identifier paths, lambdas,
   * escaped or interpolated strings, hex/scientific numbers, or reserved Haxe
   * keywords).
   */
  public static function tryParseSimpleExpr(source: String, file: String,
      startOffset: Int, position: Position): Null<Expr> {
    return tryParseSimpleInternal(source, file, startOffset, position, true);
  }

  /**
   * Attempts to construct an identifier or dotted field-access AST node for a
   * component tag name or simple expression path.
   *
   * When `allowValueKeywords` is `true`, `true`, `false`, and `null` are
   * accepted as standalone identifiers and `this` is accepted as a standalone
   * identifier or the leading receiver of a dotted chain. All other Haxe
   * keywords return `null` so callers fall back to `Context.parseInlineString`.
   */
  public static function tryParseIdentifierPath(source: String, file: String,
      startOffset: Int, position: Position,
      allowValueKeywords: Bool): Null<Expr> {
    final len = source.length;
    if (len == 0 || !isIdentStartCode(StringTools.fastCodeAt(source, 0)))
      return null;
    var firstDot = -1;
    for (idx in 1...len) {
      final c = StringTools.fastCodeAt(source, idx);
      if (c == '.'.code) {
        firstDot = idx;
        break;
      }
      if (!isIdentPartCode(c))
        return null;
    }
    if (firstDot < 0) {
      if (isValueKeyword(source))
        return allowValueKeywords ? {
          expr: EConst(CIdent(source)),
          pos: position
        } : null;
      if (isReservedKeyword(source))
        return null;
      return {expr: EConst(CIdent(source)), pos: position};
    }

    // Validate every segment before allocating any AST or Position objects.
    var segStart = 0;
    var idx = firstDot;
    while (true) {
      final segEnd = idx;
      if (segEnd <= segStart)
        return null;
      if (!isIdentStartCode(StringTools.fastCodeAt(source, segStart)))
        return null;
      for (k in (segStart + 1)...segEnd)
        if (!isIdentPartCode(StringTools.fastCodeAt(source, k)))
          return null;
      final seg = source.substr(segStart, segEnd - segStart);
      if (segStart == 0) {
        if (seg == 'this') {
          if (!allowValueKeywords)
            return null;
        } else if (isValueKeyword(seg) || isReservedKeyword(seg)) {
          return null;
        }
      } else {
        if (isValueKeyword(seg) || isReservedKeyword(seg))
          return null;
      }
      if (segEnd == len)
        break;
      segStart = segEnd + 1;
      if (segStart >= len)
        return null;
      var nextDot = len;
      for (k in segStart...len) {
        if (StringTools.fastCodeAt(source, k) == '.'.code) {
          nextDot = k;
          break;
        }
      }
      idx = nextDot;
    }

    // Build nested EField nodes with the exact min..max byte ranges of
    // Context.parseInlineString.
    var expr: Expr = {
      expr: EConst(CIdent(source.substr(0, firstDot))),
      pos: Context.makePosition({
        file: file,
        min: startOffset,
        max: startOffset + firstDot
      })
    };
    var posStart = firstDot + 1;
    while (posStart < len) {
      var nextDot = len;
      for (k in posStart...len) {
        if (StringTools.fastCodeAt(source, k) == '.'.code) {
          nextDot = k;
          break;
        }
      }
      final field = source.substr(posStart, nextDot - posStart);
      final fieldPos = nextDot == len ? position : Context.makePosition({
        file: file,
        min: startOffset,
        max: startOffset + nextDot
      });
      expr = {expr: EField(expr, field, Normal), pos: fieldPos};
      posStart = nextDot + 1;
    }
    return expr;
  }

  static function tryParseSimpleInternal(source: String, file: String,
      startOffset: Int, position: Position, allowCall: Bool): Null<Expr> {
    final len = source.length;
    if (len == 0)
      return null;
    final first = StringTools.fastCodeAt(source, 0);
    if (first == '"'.code)
      return tryParseDoubleQuotedString(source, len, position);
    if (first == "'".code)
      return tryParseSingleQuotedString(source, len, position);
    if (first >= '0'.code && first <= '9'.code)
      return tryParseNumber(source, len, 0, position);
    if (first == '-'.code && len >= 2) {
      final second = StringTools.fastCodeAt(source, 1);
      if (second >= '0'.code && second <= '9'.code)
        return tryParseNumber(source, len, 1, position);
      return null;
    }
    if (first == '!'.code)
      return tryParseLogicalNot(source, len, file, startOffset, position);
    if (isIdentStartCode(first)) {
      if (allowCall && StringTools.fastCodeAt(source, len - 1) == ')'.code) {
        final call = tryParseSimpleCall(source, len, file, startOffset,
          position);
        if (call != null)
          return call;
      }
      return tryParseIdentifierPath(source, file, startOffset, position, true);
    }
    return null;
  }

  static function tryParseLogicalNot(source: String, len: Int, file: String,
      startOffset: Int, position: Position): Null<Expr> {
    var innerStart = 1;
    while (innerStart < len
      && isAsciiWs(StringTools.fastCodeAt(source, innerStart)))
      innerStart++;
    if (innerStart >= len)
      return null;
    final innerSource = source.substr(innerStart);
    final innerPos = Context.makePosition({
      file: file,
      min: startOffset + innerStart,
      max: startOffset + len
    });
    final inner = tryParseIdentifierPath(innerSource, file,
      startOffset + innerStart, innerPos, true);
    if (inner == null)
      return null;
    return {expr: EUnop(OpNot, false, inner), pos: position};
  }

  static function tryParseSimpleCall(source: String, len: Int, file: String,
      startOffset: Int, position: Position): Null<Expr> {
    var openParen = -1;
    for (idx in 1...(len - 1)) {
      final c = StringTools.fastCodeAt(source, idx);
      if (c == '('.code) {
        openParen = idx;
        break;
      }
      if (!isIdentPartCode(c) && c != '.'.code)
        return null;
    }
    if (openParen <= 0)
      return null;
    final calleeSource = source.substr(0, openParen);
    if (isValueKeyword(calleeSource))
      return null;
    final calleePos = Context.makePosition({
      file: file,
      min: startOffset,
      max: startOffset + openParen
    });
    final callee = tryParseIdentifierPath(calleeSource, file, startOffset,
      calleePos, true);
    if (callee == null)
      return null;

    final argsStart = openParen + 1;
    final argsEnd = len - 1;
    var scan = argsStart;
    while (scan < argsEnd && isAsciiWs(StringTools.fastCodeAt(source, scan)))
      scan++;
    if (scan == argsEnd)
      return {expr: ECall(callee, []), pos: position};

    // Split top-level comma-separated simple arguments (no nested parens,
    // brackets, or braces).
    final argSpans: Array<{final start: Int; final end: Int;}> = [];
    var segStart = argsStart;
    var inSingle = false;
    var inDouble = false;
    var idx = argsStart;
    while (idx < argsEnd) {
      final c = StringTools.fastCodeAt(source, idx);
      if (inSingle) {
        if (c == '\\'.code
          || c == '$'.code
          || c == '\r'.code
          || c == '\n'.code
          || c >= 128)
          return null;
        if (c == "'".code)
          inSingle = false;
        idx++;
        continue;
      }
      if (inDouble) {
        if (c == '\\'.code || c == '\r'.code || c == '\n'.code || c >= 128)
          return null;
        if (c == '"'.code)
          inDouble = false;
        idx++;
        continue;
      }
      if (c == "'".code) {
        inSingle = true;
        idx++;
        continue;
      }
      if (c == '"'.code) {
        inDouble = true;
        idx++;
        continue;
      }
      if (c == '('.code
        || c == ')'.code
        || c == '['.code
        || c == ']'.code
        || c == '{'.code
        || c == '}'.code)
        return null;
      if (c == ','.code) {
        argSpans.push({start: segStart, end: idx});
        segStart = idx + 1;
      }
      idx++;
    }
    if (inSingle || inDouble)
      return null;
    argSpans.push({start: segStart, end: argsEnd});

    final args: Array<Expr> = [];
    for (span in argSpans) {
      var aStart = span.start;
      var aEnd = span.end;
      while (aStart < aEnd && isAsciiWs(StringTools.fastCodeAt(source, aStart)))
        aStart++;
      while (aEnd > aStart
        && isAsciiWs(StringTools.fastCodeAt(source, aEnd - 1)))
        aEnd--;
      if (aStart >= aEnd)
        return null;
      final argSource = source.substr(aStart, aEnd - aStart);
      final argPos = Context.makePosition({
        file: file,
        min: startOffset + aStart,
        max: startOffset + aEnd
      });
      final argExpr = tryParseSimpleInternal(argSource, file,
        startOffset + aStart, argPos, false);
      if (argExpr == null)
        return null;
      args.push(argExpr);
    }
    return {expr: ECall(callee, args), pos: position};
  }

  static function tryParseDoubleQuotedString(source: String, len: Int,
      position: Position): Null<Expr> {
    if (len < 2 || StringTools.fastCodeAt(source, len - 1) != '"'.code)
      return null;
    for (idx in 1...(len - 1)) {
      final c = StringTools.fastCodeAt(source, idx);
      if (c == '"'.code
        || c == '\\'.code
        || c == '\r'.code
        || c == '\n'.code
        || c >= 128)
        return null;
    }
    return {
      expr: EConst(CString(source.substr(1, len - 2), DoubleQuotes)),
      pos: position
    };
  }

  static function tryParseSingleQuotedString(source: String, len: Int,
      position: Position): Null<Expr> {
    if (len < 2 || StringTools.fastCodeAt(source, len - 1) != "'".code)
      return null;
    for (idx in 1...(len - 1)) {
      final c = StringTools.fastCodeAt(source, idx);
      if (c == "'".code
        || c == '\\'.code
        || c == '$'.code
        || c == '\r'.code
        || c == '\n'.code
        || c >= 128)
        return null;
    }
    return {
      expr: EConst(CString(source.substr(1, len - 2), SingleQuotes)),
      pos: position
    };
  }

  static function tryParseNumber(source: String, len: Int, digitStart: Int,
      position: Position): Null<Expr> {
    var dotPos = -1;
    for (idx in digitStart...len) {
      final c = StringTools.fastCodeAt(source, idx);
      if (c == '.'.code) {
        if (dotPos >= 0 || idx == digitStart || idx == len - 1)
          return null;
        dotPos = idx;
      } else if (c < '0'.code || c > '9'.code) {
        return null;
      }
    }
    if (dotPos >= 0)
      return {expr: EConst(CFloat(source, null)), pos: position};
    if (len - digitStart > 1
      && StringTools.fastCodeAt(source, digitStart) == '0'.code)
      return null;
    return {expr: EConst(CInt(source, null)), pos: position};
  }

  static inline function isAsciiWs(c: Int): Bool
    return c == ' '.code || c == '\t'.code || c == '\r'.code || c == '\n'.code;

  static inline function isIdentStartCode(c: Int): Bool
    return (c >= 'A'.code && c <= 'Z'.code)
      || (c >= 'a'.code && c <= 'z'.code) || c == '_'.code;

  static inline function isIdentPartCode(c: Int): Bool
    return isIdentStartCode(c) || (c >= '0'.code && c <= '9'.code);

  static function isValueKeyword(ident: String): Bool {
    return switch ident {
      case 'true' | 'false' | 'null' | 'this': true;
      default: false;
    };
  }

  static function isReservedKeyword(ident: String): Bool {
    return switch ident {
      case 'abstract' | 'break' | 'case' | 'cast' | 'catch' | 'class' |
        'continue' | 'default' | 'do' | 'dynamic' | 'else' | 'enum' |
        'extends' | 'extern' | 'final' | 'for' | 'function' | 'if' |
        'implements' | 'import' | 'in' | 'inline' | 'interface' | 'macro' |
        'new' | 'operator' | 'overload' | 'override' | 'package' | 'private' |
        'public' | 'return' | 'static' | 'super' | 'switch' | 'throw' |
        'try' | 'typedef' | 'untyped' | 'using' | 'var' | 'while':
        true;
      default:
        false;
    };
  }
}
#end

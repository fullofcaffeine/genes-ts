package tests.hxxfastexpr;

#if macro
import genes.react.internal.HxxFastExpr;
import haxe.macro.Context;
import haxe.macro.Expr;
#end

/**
 * Verifies that `genes.react.internal.HxxFastExpr` produces the exact same
 * Haxe AST and byte-offset positions as `Context.parseInlineString` for every
 * supported fast-path expression and component tag, and returns `null` for
 * every unsupported syntax so callers fall back to Haxe's parser.
 *
 * `test.hxml` invokes `HxxFastExprProbe.validate()` during `yarn test`.
 */
class HxxFastExprProbe {
  public static macro function validate(): Expr {
    final file = 'HxxFastExprProbe.hx';
    final startOffset = 4096;

    final simpleCases = [
      'Welcome',
      'x',
      '_value2',
      'true',
      'false',
      'null',
      'this',
      'DualJsxMain.RequiredChildHost',
      'a.b.c',
      'a.b.c.d',
      'this.props.value',
      '0',
      '42',
      '-1',
      '-42',
      '0.5',
      '2.5',
      '-2.5',
      '""',
      '"hello"',
      '"hello world"',
      "''",
      "'hello'",
      '!flag',
      '!a.b',
      '! a.b',
      '!this.disabled',
      'fn()',
      'fn(   )',
      'obj.fn()',
      'this.fn()',
      'fn(a, b.c, "x", \'y\', 1, -2.5, !flag)',
      'RetainedPropsOrder.recordProp(props.value)',
      'styles.cx( "a" , item.name , 0 )'
    ];
    for (source in simpleCases) {
      final pos = Context.makePosition({
        file: file,
        min: startOffset,
        max: startOffset + source.length
      });
      final fast = HxxFastExpr.tryParseSimpleExpr(source, file, startOffset,
        pos);
      if (fast == null)
        Context.fatalError('HxxFastExprProbe: expected fast-path hit for `'
          + source
          + '`',
          Context.currentPos());
      final parsed = Context.parseInlineString(source, pos);
      final fastShape = describeExpr(fast);
      final parsedShape = describeExpr(parsed);
      if (fastShape != parsedShape)
        Context.fatalError('HxxFastExprProbe: AST mismatch for `'
          + source
          + '`\n  fast:   '
          + fastShape
          + '\n  parsed: '
          + parsedShape,
          Context.currentPos());
    }

    final fallbackCases = [
      '',
      'if',
      'new',
      'cast',
      'super',
      'class',
      'final',
      'return',
      'true.foo',
      'false.foo',
      'null.foo',
      'a.class',
      'a.this',
      'a.true',
      'a..b',
      '.a',
      'a.',
      '00',
      '-00',
      '0x10',
      '1e5',
      '- 1',
      '-x',
      '!1',
      '!fn()',
      '"a\\"b"',
      '"a\nb"',
      '"caf\u00e9"',
      '"a" + "b"',
      "'a\\'b'",
      "'a\nb'",
      "'caf\u00e9'",
      "'a$b'",
      "'a$b c'",
      't("caf\u00e9", x)',
      'a + b',
      'fn(a,)',
      'fn(,a)',
      'fn(g(x))',
      'fn(a).b',
      'fn([a])',
      'fn({a: 1})',
      'true()',
      'false()',
      'null()',
      'this()',
      'event -> event.key',
      'a ? b : c',
      '<span />'
    ];
    for (source in fallbackCases) {
      final pos = Context.makePosition({
        file: file,
        min: startOffset,
        max: startOffset + source.length
      });
      final fast = HxxFastExpr.tryParseSimpleExpr(source, file, startOffset,
        pos);
      if (fast != null)
        Context.fatalError('HxxFastExprProbe: expected fallback (null) for `'
          + source
          + '`, got '
          + describeExpr(fast),
          Context.currentPos());
    }

    final tagCases = ['Welcome', 'DualJsxMain.RequiredChildHost', 'Ui.Card.Header'];
    for (source in tagCases) {
      final pos = Context.makePosition({
        file: file,
        min: startOffset,
        max: startOffset + source.length
      });
      final fast = HxxFastExpr.tryParseIdentifierPath(source, file,
        startOffset, pos, false);
      if (fast == null)
        Context.fatalError('HxxFastExprProbe: expected tag fast-path hit for `'
          + source
          + '`',
          Context.currentPos());
      final parsed = Context.parseInlineString(source, pos);
      final fastShape = describeExpr(fast);
      final parsedShape = describeExpr(parsed);
      if (fastShape != parsedShape)
        Context.fatalError('HxxFastExprProbe: tag AST mismatch for `'
          + source
          + '`\n  fast:   '
          + fastShape
          + '\n  parsed: '
          + parsedShape,
          Context.currentPos());
    }

    for (source in ['true', 'false', 'null', 'this', 'this.Card', 'if', 'my-el']) {
      final pos = Context.makePosition({
        file: file,
        min: startOffset,
        max: startOffset + source.length
      });
      final fast = HxxFastExpr.tryParseIdentifierPath(source, file,
        startOffset, pos, false);
      if (fast != null)
        Context.fatalError('HxxFastExprProbe: expected tag fallback for `'
          + source
          + '`, got '
          + describeExpr(fast),
          Context.currentPos());
    }

    return macro {};
  }

  #if macro
  static function describeExpr(expr: Expr): String {
    final info = Context.getPosInfos(expr.pos);
    final span = '@' + info.file + ':' + info.min + '..' + info.max;
    return switch expr.expr {
      case EConst(c):
        'EConst(' + Std.string(c) + ')' + span;
      case EField(owner, field, kind):
        'EField(' + describeExpr(owner) + ',' + field + ',' +
        Std.string(kind) + ')' + span;
      case EUnop(op, postFix, inner):
        'EUnop(' + Std.string(op) + ',' + postFix + ',' + describeExpr(inner) +
        ')' + span;
      case ECall(callee, params):
        'ECall('
        + describeExpr(callee)
        + ',['
        + [for (p in params) describeExpr(p)].join(',') + '])' + span;
      default:
        Std.string(expr.expr) + span;
    };
  }
  #end
}

package genes.react;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;
import genes.react.internal.HxxComponentTag;
import genes.react.internal.HxxDisplay;
import genes.react.internal.HxxFastExpr;
import genes.react.internal.JsxContext;
import genes.react.internal.JsxContext.JsxContextProp;
import genes.react.internal.JsxContext.JsxPropsContract;
#end

/**
 * Parses string-literal HXX and returns a normal typed React element.
 *
 * Why: Haxe's inline XML-like syntax cannot express every JSX shape, notably a
 * fragment root. Generated migration code also benefits from one stable macro
 * entry point.
 *
 * What: `jsx('<Button label="Save" />')` accepts a literal template whose
 * `{...}` sections are parsed as real Haxe expressions with authored spans.
 *
 * How: the macro builds typed linked records rather than heterogeneous arrays.
 * Haxe therefore retains each property's and child's exact type. `JsxPlan`
 * consumes the records once and all four output profiles share its checked
 * intent. No parser object or marker call remains in emitted code.
 */
class JSX {
  /**
   * Compile-time JSX/HXX-style authoring macro.
   *
   * Example:
   *   import genes.react.JSX.*;
   *   return jsx('<div className={x}>Hello</div>');
   *
   * The string must be a literal so parsing and source positions stay
   * deterministic. The result is a typed call tree using
   * `genes.react.internal.Jsx` marker protocol; `JsxPlan` validates and lowers
   * it to typed TSX/createElement, type-erased JSX, or classic runtime calls.
   *
   * In an editor request (hover, definition, references) with the cursor in
   * the markup, Haxe has already wrapped the literal in `EDisplay` before this
   * macro runs, because the literal is the innermost expression it can see.
   * The macro accepts that wrapper and lets `HxxDisplay` move the marker to
   * the authored expression under the cursor.
   */
  public static macro function jsx(template: Expr): Expr {
    // The list-key check reads only classes whose markup Haxe expands in
    // this request; see `ReactListKeysMacro.markupClasses`.
    genes.react.ReactListKeysMacro.noteMarkupClass();
    final pos = template.pos;
    final source = switch template.expr {
      case EConst(CString(s, _)) | EDisplay({expr: EConst(CString(s, _))}, _):
        s;
      default:
        Context.error('jsx() expects a string literal', pos);
    };

    final parser = new Parser(source, pos, HxxDisplay.forTemplate(pos));
    final nodes = parser.parseTopLevel();
    if (nodes.length == 0)
      Context.error('jsx() expects at least one root node', pos);

    final rootExpr = switch nodes {
      case [single]:
        parser.childToExpr(single);
      default:
        // Multiple roots => wrap in fragment.
        parser.fragmentToExpr(nodes);
    }

    return rootExpr;
  }
}

#if macro
private enum JsxChild {
  Text(value: String, pos: Position);
  Expr(expr: Expr);
  Element(el: JsxElement);
  Fragment(children: Array<JsxChild>, pos: Position);
}

private typedef JsxAttr = {
  final kind: JsxAttrKind;
  final pos: Position;
}

private enum JsxAttrKind {
  /** A named attribute; `namePos` is the range of its name. */
  Normal(name: String, namePos: Position, value: Null<JsxAttrValue>);

  Spread(expr: Expr);
}

private enum JsxAttrValue {
  Str(value: String);
  Expr(expr: Expr);
}

private typedef JsxElement = {
  final tag: String;
  final attrs: Array<JsxAttr>;
  final children: Array<JsxChild>;
  final selfClosing: Bool;
  final pos: Position;
  final tagPos: Position;

  /**
   * The part of the start tag after the tag name, up to `>` or `/>`: the
   * attributes and the space around them.
   */
  final attributesPos: Position;
}

private class Parser {
  final input: String;
  final inputLength: Int;
  final pos: Position;
  final file: String;
  final contentStart: Int;
  final isDisplay: Bool;

  /**
   * The editor-request helper when this compilation asks about a cursor
   * inside this template; `null` in every normal build.
   */
  final display: Null<HxxDisplay>;

  var i: Int = 0;

  public function new(input: String, pos: Position, display: Null<HxxDisplay>) {
    this.input = input;
    this.inputLength = input.length;
    this.pos = pos;
    this.display = display;
    this.isDisplay = Context.defined('display');
    final info = Context.getPosInfos(pos);
    file = info.file;
    contentStart = info.max - info.min == inputLength ? info.min : info.min + 1;
  }

  public function parseTopLevel(): Array<JsxChild> {
    final children = parseChildren(null);
    return normalizeChildren(children);
  }

  public function childToExpr(child: JsxChild): Expr {
    return switch child {
      case Text(v, childPos):
        withPosition(macro $v{v}, childPos);
      case Expr(e):
        e;
      case Fragment(children, fragmentPos):
        withPosition(macro genes.react.internal.Jsx.__hxxFrag($e{hxxProof(fragmentPos)},
          $e{childrenToCarrier(children)}),
          fragmentPos);
      case Element(el):
        elementToExpr(el, false);
    }
  }

  public function fragmentToExpr(children: Array<JsxChild>): Expr {
    return
      withPosition(macro genes.react.internal.Jsx.__hxxFrag($e{hxxProof(pos)},
        $e{childrenToCarrier(children)}),
      pos);
  }

  function elementToExpr(el: JsxElement, hxxNestedChild: Bool): Expr {
    final intrinsic = isIntrinsicTag(el.tag);
    // An editor request with the cursor on a component tag needs only the
    // tag's own type, so contextual typing is skipped below. A completion
    // request also leaves the tag untyped here: an unfinished name such as
    // `<Bad|` would fail as an unknown identifier before Haxe could answer
    // the completion. Normal builds always type the tag, so they keep
    // reporting that error. `HxxComponentTag` resolves every other
    // component tag, including a module field of the current package.
    final cursorInTag = display != null && !intrinsic
      && display.encloses(el.tagPos);
    final completingTag = cursorInTag && display.completion;
    final component = if (intrinsic) null else HxxComponentTag.resolve(el.tag,
      el.tagPos, !completingTag, cursorInTag);
    final tagExpr: Expr = if (component == null) withPosition(macro $v{el.tag},
      el.tagPos) else markDisplay(component.expr);
    final componentType = component == null ? null : component.type;

    var hasContextualFunction = false;
    if (!cursorInTag) {
      for (attr in el.attrs) {
        switch attr.kind {
          case Normal(_, _, Expr(found))
            if (JsxContext.isContextualFunction(found)):
            hasContextualFunction = true;
            break;
          default:
        }
      }
    }

    var contract: Null<JsxPropsContract> = null;
    var props: Expr = macro {__genesJsxPropsEnd: true};
    if (hasContextualFunction || display != null) {
      final contextProps: Array<JsxContextProp> = [];
      final originalValues: Map<Int, Expr> = [];
      for (index in 0...el.attrs.length) {
        switch el.attrs[index].kind {
          case Normal(name, _, value):
            final expression: Expr = switch value {
              case null: withPosition(macro true, el.attrs[index].pos);
              case Str(s): withPosition(macro $v{s}, el.attrs[index].pos);
              case Expr(found): found;
            }
            originalValues.set(index, expression);
            contextProps.push({index: index, name: name, value: expression});
          case Spread(_):
        }
      }
      // The contract serves both contextual typing and the prop-name probe.
      contract = if (cursorInTag) null else JsxContext.propsContract(el.tag,
        tagExpr, componentType, intrinsic);
      final contextual = JsxContext.contextualize(contract, contextProps,
        display != null);

      for (offset in 0...el.attrs.length) {
        final index = el.attrs.length - offset - 1;
        final attr = el.attrs[index];
        switch attr.kind {
          case Normal(name, _, _):
            final valueExpr = contextual.exists(index) ? contextual.get(index) : originalValues.get(index);
            props = macro {
              __genesJsxPropName: $v{name},
              __genesJsxPropValue: $valueExpr,
              __genesJsxPropNext: $props
            };
          case Spread(e):
            props = macro {
              __genesJsxSpreadValue: $e,
              __genesJsxPropNext: $props
            };
        }
      }
    } else {
      if (!cursorInTag)
        JsxContext.ensureDependencies(el.tag, tagExpr, componentType,
          intrinsic);
      if (el.attrs.length > 0) {
        for (offset in 0...el.attrs.length) {
          final index = el.attrs.length - offset - 1;
          final attr = el.attrs[index];
          switch attr.kind {
            case Normal(name, _, value):
              final valueExpr: Expr = switch value {
                case null: withPosition(macro true, attr.pos);
                case Str(s): withPosition(macro $v{s}, attr.pos);
                case Expr(found): found;
              };
              props = macro {
                __genesJsxPropName: $v{name},
                __genesJsxPropValue: $valueExpr,
                __genesJsxPropNext: $props
              };
            case Spread(e):
              props = macro {
                __genesJsxSpreadValue: $e,
                __genesJsxPropNext: $props
              };
          }
        }
      }
    }

    final children = normalizeChildren(el.children);
    final childrenCarrier = childrenToCarrier(children);
    final marker = hxxNestedChild ? macro genes.react.internal.Jsx.__hxxChildJsx($tagExpr,
      $props,
      $childrenCarrier) : macro genes.react.internal.Jsx.__hxxJsx($e{hxxProof(el.pos)},
        $tagExpr, $props, $childrenCarrier);
    final element = withPosition(marker, el.pos);
    final probe = propProbe(el, contract);
    return if (probe == null) element else withPosition(macro {
      $probe;
      $element;
    }, el.pos);
  }

  /**
   * Returns the editor probe for a prop name or an empty attribute slot
   * under the cursor in the start tag of `el`, or `null`. Only an editor
   * request whose cursor is in this template builds one, so normal builds
   * are unchanged. See "Prop names" in `HxxDisplay`.
   *
   * The caller places the probe before the element in a block. Haxe types
   * it first and answers the request with it; the element is not typed.
   */
  function propProbe(el: JsxElement,
      contract: Null<JsxPropsContract>): Null<Expr> {
    final active = display;
    if (active == null || contract == null)
      return null;
    final attributes: Array<Position> = [];
    for (attr in el.attrs) {
      switch attr.kind {
        case Normal(name, namePos, _) if (active.encloses(namePos)):
          return active.propName(contract, name, namePos);
        default:
      }
      attributes.push(attr.pos);
    }
    return active.propSlot(contract, el.attributesPos, attributes);
  }

  /**
   * Converts one direct child while retaining who created nested markup.
   *
   * Why: Haxe may lift a nested marker into a temporary. Source JSX can remove
   * that temporary only when the HXX parser—not user code or another macro—owns
   * it. Source positions cannot prove that ownership because generated and
   * authored expressions may legitimately share a range.
   *
   * What/How: nested elements and fragments use distinct typed extern calls.
   * Text and authored `{expression}` children keep their ordinary values. All
   * marker variants have the same semantic result; only `JsxPlan` observes the
   * provenance difference before an emitter chooses target syntax.
   */
  function childToCarrierValue(child: JsxChild): Expr {
    return switch child {
      case Element(element):
        elementToExpr(element, true);
      case Fragment(children, fragmentPos):
        withPosition(macro genes.react.internal.Jsx.__hxxChildFrag($e{childrenToCarrier(children)}),
          fragmentPos);
      case Text(_, _) | Expr(_):
        childToExpr(child);
    }
  }

  public function childrenToCarrier(children: Array<JsxChild>): Expr {
    var carrier: Expr = macro {__genesJsxChildrenEnd: true};
    var index = children.length - 1;
    while (index >= 0) {
      final value = childToCarrierValue(children[index]);
      carrier = macro {
        __genesJsxChildValue: $value,
        __genesJsxChildNext: $carrier
      };
      index--;
    }
    return carrier;
  }

  function isIntrinsicTag(tag: String): Bool {
    if (tag == null || tag.length == 0)
      return false;
    final first = StringTools.fastCodeAt(tag, 0);
    return (first >= 'a'.code && first <= 'z'.code) || tag.indexOf('-') >= 0;
  }

  function normalizeChildren(children: Array<JsxChild>): Array<JsxChild> {
    final out: Array<JsxChild> = [];
    for (c in children) {
      switch c {
        case Text(v, childPos):
          final norm = normalizeText(v);
          if (norm.length == 0)
            continue;
          // Coalesce adjacent text nodes.
          if (out.length > 0) {
            switch out[out.length - 1] {
              case Text(prev, previousPos):
                out[out.length
                  - 1] = Text(normalizeText(prev + norm),
                  mergePositions(previousPos, childPos));
              default:
                out.push(Text(norm, childPos));
            }
          } else {
            out.push(Text(norm, childPos));
          }
        case _:
          out.push(c);
      }
    }
    return out;
  }

  static function normalizeText(s: String): String {
    // Collapse whitespace so indentation/newlines in templates don't create
    // accidental whitespace-only text nodes (similar to typical JSX authoring).
    final len = s.length;
    if (len == 0)
      return '';
    var hasNonSpace = false;
    var needsCollapse = false;
    var prevSpace = false;
    for (idx in 0...len) {
      final c = StringTools.fastCodeAt(s, idx);
      if (c == ' '.code) {
        if (prevSpace)
          needsCollapse = true;
        prevSpace = true;
      } else if (c == '\t'.code || c == '\r'.code || c == '\n'.code) {
        needsCollapse = true;
        prevSpace = true;
      } else {
        prevSpace = false;
        if (!(c > 8 && c < 14))
          hasNonSpace = true;
      }
    }
    // Drop whitespace-only nodes, but preserve meaningful boundary spaces
    // ("Hello <span/> World") by not trimming.
    if (!hasNonSpace)
      return '';
    if (!needsCollapse)
      return s;
    final buf = new StringBuf();
    var inWs = false;
    var runStart = 0;
    for (idx in 0...len) {
      final c = StringTools.fastCodeAt(s, idx);
      if (c == ' '.code || c == '\t'.code || c == '\r'.code || c == '\n'.code) {
        if (!inWs) {
          if (idx > runStart)
            buf.addSub(s, runStart, idx - runStart);
          buf.addChar(' '.code);
          inWs = true;
        }
      } else if (inWs) {
        inWs = false;
        runStart = idx;
      }
    }
    if (!inWs && len > runStart)
      buf.addSub(s, runStart, len - runStart);
    return buf.toString();
  }

  function parseChildren(untilClosingTag: Null<String>): Array<JsxChild> {
    final out: Array<JsxChild> = [];
    while (i < inputLength) {
      final ch = StringTools.fastCodeAt(input, i);
      if (ch == '<'.code) {
        if (i + 1 < inputLength) {
          final next = StringTools.fastCodeAt(input, i + 1);
          // Fragment open: <>
          if (next == '>'.code) {
            final fragmentStart = i;
            i += 2; // consume "<>"
            final children = normalizeChildren(parseChildren(''));
            out.push(Fragment(children, sourcePosition(fragmentStart, i)));
            continue;
          }
          if (next == '/'.code) {
            // Closing tag.
            final closing = parseClosingTag();
            if (untilClosingTag == null)
              Context.error('Unexpected closing tag </$closing>', pos);
            if (closing != untilClosingTag)
              Context.error('Mismatched closing tag </$closing> (expected </$untilClosingTag>)',
                pos);
            break;
          }
        }
        out.push(Element(parseElement()));
        continue;
      }
      if (ch == '{'.code) {
        out.push(Expr(parseBraceExpr()));
        continue;
      }
      final textStart = i;
      out.push(Text(readText(), sourcePosition(textStart, i)));
    }
    return out;
  }

  function parseElement(): JsxElement {
    final elementStart = i;
    expectChar('<'.code, '<');
    skipWs(true);
    final tagStart = i;
    final tag = readTagName();
    final tagPos = sourcePosition(tagStart, i);
    final attributesStart = i;
    final attrs = parseAttributes();
    final attributesPos = sourcePosition(attributesStart, i);

    // Self closing?
    if (tryConsumeSelfClose()) {
      return {
        tag: tag,
        attrs: attrs,
        children: [],
        selfClosing: true,
        pos: sourcePosition(elementStart, i),
        tagPos: tagPos,
        attributesPos: attributesPos
      };
    }

    expectChar('>'.code, '>');
    final children = parseChildren(tag);
    return {
      tag: tag,
      attrs: attrs,
      children: children,
      selfClosing: false,
      pos: sourcePosition(elementStart, i),
      tagPos: tagPos,
      attributesPos: attributesPos
    };
  }

  function parseClosingTag(): String {
    expectChar('<'.code, '<');
    expectChar('/'.code, '/');
    // Fragment close: </>
    if (i < inputLength && StringTools.fastCodeAt(input, i) == '>'.code) {
      i++;
      return '';
    }
    skipWs(true);
    final name = readTagName();
    skipWs(true);
    expectChar('>'.code, '>');
    return name;
  }

  function parseAttributes(): Array<JsxAttr> {
    final attrs: Array<JsxAttr> = [];
    while (true) {
      skipWs(true);
      if (i >= inputLength)
        Context.error('Unexpected end of input while reading attributes', pos);
      final ch = StringTools.fastCodeAt(input, i);
      if (ch == '>'.code || isSelfCloseAt(i))
        break;
      final attrStart = i;

      // Spread attribute: {...expr}
      if (ch == '{'.code) {
        final spreadExpr = parseSpreadAttribute();
        attrs.push({
          kind: Spread(spreadExpr),
          pos: sourcePosition(attrStart, i)
        });
        continue;
      }

      final name = readAttrName();
      final namePos = sourcePosition(attrStart, i);
      skipWs(true);
      if (i < inputLength && StringTools.fastCodeAt(input, i) == '='.code) {
        i++;
        skipWs(true);
        final value = if (i < inputLength) {
          switch StringTools.fastCodeAt(input, i) {
            case '"'.code | "'".code:
              Str(readQuotedString());
            case '{'.code:
              Expr(parseBraceExpr());
            default:
              // Best-effort: treat bare value as string token.
              Str(readBareToken());
          }
        } else {
          Str(readBareToken());
        };
        attrs.push({
          kind: Normal(name, namePos, value),
          pos: sourcePosition(attrStart, i)
        });
      } else {
        // Boolean attribute. It ends with its name: the white space after it,
        // which the search for `=` has read, belongs to the next slot.
        attrs.push({
          kind: Normal(name, namePos, null),
          pos: namePos
        });
      }
    }
    return attrs;
  }

  function parseSpreadAttribute(): Expr {
    final content = readBraceContent();
    final trimmed = StringTools.trim(content.raw);
    if (!StringTools.startsWith(trimmed, '...'))
      Context.error('Expected spread attribute like `{...props}`',
        sourcePosition(content.start, content.end));
    final exprStr = StringTools.trim(trimmed.substr(3));
    if (exprStr.length == 0)
      Context.error('Spread attribute missing expression',
        sourcePosition(content.start, content.end));
    final expressionOffset = content.raw.indexOf(exprStr);
    final exprStart = content.start + expressionOffset;
    return authoredExpr(exprStr, exprStart,
      sourcePosition(exprStart, exprStart + exprStr.length));
  }

  function parseBraceExpr(): Expr {
    final content = readBraceContent();
    final exprStr = StringTools.trim(content.raw);
    if (exprStr.length == 0) {
      final emptyPosition = sourcePosition(content.start, content.end);
      final active = display;
      final placeholder = active == null ? null : active.emptySection(emptyPosition);
      if (placeholder != null)
        return placeholder;
      Context.error('Empty `{}` expression in jsx()', emptyPosition);
    }
    final expressionOffset = content.raw.indexOf(exprStr);
    final exprStart = content.start + expressionOffset;
    return authoredExpr(exprStr, exprStart,
      sourcePosition(exprStart, exprStart + exprStr.length));
  }

  /**
   * Parses one `{expr}` section as Haxe at its authored source range.
   *
   * Common simple expressions (identifiers, dotted field chains, unsigned
   * numbers, and unescaped strings) bypass `Context.parseInlineString` when
   * no editor cursor lies inside `position`. Otherwise Haxe's inline parser
   * runs, and an editor marker is placed before nested `@:markup` becomes a
   * `jsx()` call so only parser output is searched for the cursor.
   */
  function authoredExpr(source: String, startOffset: Int,
      position: Position): Expr {
    if (display == null || !display.encloses(position)) {
      final fast = HxxFastExpr.tryParseSimpleExpr(source, file,
        contentStart + startOffset, position);
      if (fast != null)
        return fast;
    }
    final expr = markDisplay(Context.parseInlineString(source, position));
    if (source.indexOf('<') >= 0 || source.indexOf('markup') >= 0)
      InlineMarkup.rewriteMarkupInPlace(expr);
    return expr;
  }

  /** Marks the expression under an editor cursor; see `HxxDisplay`. */
  function markDisplay(expr: Expr): Expr {
    final active = display;
    return active == null ? expr : active.mark(expr);
  }

  function readText(): String {
    final start = i;
    while (i < inputLength) {
      final ch = StringTools.fastCodeAt(input, i);
      if (ch == '<'.code || ch == '{'.code)
        break;
      i++;
    }
    return input.substr(start, i - start);
  }

  function readTagName(): String {
    final start = i;
    while (i < inputLength) {
      if (!isTagNameCode(StringTools.fastCodeAt(input, i)))
        break;
      i++;
    }
    if (i == start)
      Context.error('Expected tag name', pos);
    return input.substr(start, i - start);
  }

  function readAttrName(): String {
    final start = i;
    while (i < inputLength) {
      final ch = StringTools.fastCodeAt(input, i);
      if (ch == '='.code || ch == '>'.code || ch == '/'.code || isWsCode(ch))
        break;
      i++;
    }
    if (i == start)
      Context.error('Expected attribute name', pos);
    return input.substr(start, i - start);
  }

  function readBareToken(): String {
    final start = i;
    while (i < inputLength) {
      final ch = StringTools.fastCodeAt(input, i);
      if (isWsCode(ch) || ch == '>'.code || isSelfCloseAt(i))
        break;
      i++;
    }
    return input.substr(start, i - start);
  }

  function readQuotedString(): String {
    final quote = StringTools.fastCodeAt(input, i);
    i++; // consume quote
    final start = i;
    while (i < inputLength) {
      final ch = StringTools.fastCodeAt(input, i);
      if (ch == '\\'.code) {
        i += 2;
        continue;
      }
      if (ch == quote)
        break;
      i++;
    }
    if (i >= inputLength)
      Context.error('Unterminated string literal in jsx()', pos);
    final s = input.substr(start, i - start);
    i++; // consume closing quote
    return s;
  }

  function readBraceContent(): {
    final raw: String;
    final start: Int;
    final end: Int;
  } {
    expectChar('{'.code, '{');
    final start = i;
    var depth = 1;
    var inSingle = false;
    var inDouble = false;
    while (i < inputLength) {
      final ch = StringTools.fastCodeAt(input, i);
      if (ch == '\\'.code) {
        i += 2;
        continue;
      }
      if (!inDouble && ch == "'".code) {
        inSingle = !inSingle;
        i++;
        continue;
      }
      if (!inSingle && ch == '"'.code) {
        inDouble = !inDouble;
        i++;
        continue;
      }
      if (!inSingle && !inDouble) {
        if (ch == '{'.code) {
          depth++;
          i++;
          continue;
        }
        if (ch == '}'.code) {
          depth--;
          if (depth == 0) {
            final end = i;
            final raw = input.substr(start, end - start);
            i++; // consume final }
            return {raw: raw, start: start, end: end};
          }
          i++;
          continue;
        }
      }
      i++;
    }
    Context.error('Unterminated `{...}` in jsx()', sourcePosition(start, i));
    return {raw: '', start: start, end: i};
  }

  inline function isSelfCloseAt(index: Int): Bool
    return index + 1 < inputLength
      && StringTools.fastCodeAt(input, index) == '/'.code
      && StringTools.fastCodeAt(input, index + 1) == '>'.code;

  inline function tryConsumeSelfClose(): Bool {
    if (!isSelfCloseAt(i))
      return false;
    i += 2;
    return true;
  }

  function expectChar(code: Int, label: String): Void {
    if (i >= inputLength || StringTools.fastCodeAt(input, i) != code)
      Context.error('Expected `' + label + '` in jsx()',
        sourcePosition(i, i + 1));
    i++;
  }

  function sourcePosition(start: Int, end: Int): Position {
    final safeStart = start < 0 ? 0 : (start > inputLength ? inputLength : start);
    final safeEnd = end < safeStart ? safeStart : (end > inputLength ? inputLength : end);
    return Context.makePosition({
      file: file,
      min: contentStart + safeStart,
      max: contentStart + safeEnd
    });
  }

  static function withPosition(expression: Expr, position: Position): Expr {
    expression.pos = position;
    return expression;
  }

  /**
   * Creates the forgeable hint that starts conservative root analysis.
   *
   * In an editor request, Haxe treats a cursor inside a metadata entry's
   * position as a question about that metadata
   * (`DisplayEmitter.check_display_metadata`): completion anywhere in the
   * element listed every metadata name, and hover described
   * `@:privateAccess`. The entry is generated, not authored, so editor
   * requests give it Haxe's empty position, which contains no cursor. Normal
   * builds keep the element span unchanged.
   */
  function hxxProof(position: Position): Expr {
    final candidate = macro genes.react.internal.HxxRootCandidate.issue;
    candidate.pos = position;
    final metadataPosition = isDisplay ? Context.makePosition({
      file: '?',
      min: -1,
      max: -1
    }) : position;
    return switch candidate.expr {
      case EField(owner, field):
        {
          expr: EMeta({
            name: ':privateAccess',
            params: [],
            pos: metadataPosition
          }, {expr: EField(owner, field), pos: position}),
          pos: position
        };
      default:
        Context.error('Internal HXX candidate issuer must be a direct field',
          position);
    }
  }

  static function mergePositions(left: Position, right: Position): Position {
    final leftInfo = Context.getPosInfos(left);
    final rightInfo = Context.getPosInfos(right);
    return Context.makePosition({
      file: leftInfo.file,
      min: leftInfo.min < rightInfo.min ? leftInfo.min : rightInfo.min,
      max: leftInfo.max > rightInfo.max ? leftInfo.max : rightInfo.max
    });
  }

  static inline function isWsCode(c: Int): Bool
    return c == ' '.code || c == '\t'.code || c == '\r'.code || c == '\n'.code;

  function skipWs(inTag: Bool) {
    while (i < inputLength && isWsCode(StringTools.fastCodeAt(input, i)))
      i++;
  }

  static inline function isTagNameCode(c: Int): Bool
    return (c >= 'a'.code && c <= 'z'.code)
      || (c >= 'A'.code && c <= 'Z'.code)
      || (c >= '0'.code && c <= '9'.code) || c == '_'.code || c == '-'.code
      || c == '.'.code || c == ':'.code; // allow namespaced tags
}
#end

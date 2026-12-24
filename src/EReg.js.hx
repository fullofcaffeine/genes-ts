/*
 * Copyright (C)2005-2019 Haxe Foundation
 *
 * Permission is hereby granted, free of charge, to any person obtaining a
 * copy of this software and associated documentation files (the "Software"),
 * to deal in the Software without restriction, including without limitation
 * the rights to use, copy, modify, merge, publish, distribute, sublicense,
 * and/or sell copies of the Software, and to permit persons to whom the
 * Software is furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 * FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
 * DEALINGS IN THE SOFTWARE.
 */
// Why: this complete stdlib module is distributed from Genes' library
// classpath, so Haxe no longer recognizes its source path as part of `std/`.
// What: keep the official module's field-level `-dce std` behavior.
// How: Haxe's compiler-authored `@:dce` metadata makes this class eligible for
// dead-code elimination outside Haxe's stdlib path. Used fields remain
// available; unused fields are pruned as before.

@:dce
@:coreApi class EReg {
  var r: HaxeRegExp;

  public inline function new(r: String, opt: String): Void {
    this.r = new HaxeRegExp(r,
      opt.split("u").join("")); // 'u' (utf8) depends on page encoding
  }

  public function match(s: String): Bool {
    if (r.global)
      r.lastIndex = 0;
    r.m = r.exec(s);
    r.s = s;
    return (r.m != null);
  }

  public function matched(n: Int): String {
    return if (r.m != null && n >= 0 && n < r.m.length) r.m[n] else
      throw "EReg::matched";
  }

  public function matchedLeft(): String {
    // The pattern object has no searched string until the first search.
    // Test both stored values, so that the read below needs no assertion.
    if (r.m == null || r.s == null)
      throw "No string matched";
    return r.s.substr(0, r.m.index);
  }

  public function matchedRight(): String {
    // See `matchedLeft`: the searched string is stored with the match.
    if (r.m == null || r.s == null)
      throw "No string matched";
    var sz = r.m.index + r.m[0].length;
    return r.s.substr(sz, r.s.length - sz);
  }

  public function matchedPos(): {pos: Int, len: Int} {
    if (r.m == null)
      throw "No string matched";
    return {pos: r.m.index, len: r.m[0].length};
  }

  public function matchSub(s: String, pos: Int, len: Int = -1): Bool {
    return if (r.global) {
      r.lastIndex = pos;
      r.m = r.exec(len < 0 ? s : s.substr(0, pos + len));
      var b = r.m != null;
      if (b) {
        r.s = s;
      }
      b;
    } else {
      // TODO: check some ^/$ related corner cases
      var b = match(len < 0 ? s.substr(pos) : s.substr(pos, len));
      // `match` returns true only after it stores a match. A caller of this
      // method cannot see that fact in a Bool, so test the stored match too.
      if (b && r.m != null) {
        r.s = s;
        r.m.index += pos;
      }
      b;
    }
  }

  public function split(s: String): Array<String> {
    // we can't use directly s.split because it's ignoring the 'g' flag
    var d = "#__delim__#";
    return replace(s, d).split(d);
  }

  public inline function replace(s: String, by: String): String {
    return (cast s).replace(r, by);
  }

  public function map(s: String, f: EReg->String): String {
    var offset = 0;
    var buf = new StringBuf();
    do {
      if (offset >= s.length)
        break;
      else if (!matchSub(s, offset)) {
        buf.add(s.substr(offset));
        break;
      }
      var p = matchedPos();
      buf.add(s.substr(offset, p.pos - offset));
      buf.add(f(this));
      if (p.len == 0) {
        buf.add(s.substr(p.pos, 1));
        offset = p.pos + 1;
      } else
        offset = p.pos + p.len;
    } while (r.global);
    if (!r.global && offset > 0 && offset < s.length)
      buf.add(s.substr(offset));
    return buf.toString();
  }

  public static inline function escape(s: String): String {
    return (cast s).replace(escapeRe, "\\$&");
  }

  static var escapeRe = new js.lib.RegExp("[.*+?^${}()|[\\]\\\\]", "g");
}

@:native("RegExp")
private extern class HaxeRegExp extends js.lib.RegExp {
  var m: js.lib.RegExp.RegExpMatch;
  var s: String;
}

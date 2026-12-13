package tests.haxedependencies;

#if macro
import genes.incremental.HaxeDependencies;
import genes.incremental.HaxeDependencies.IndexedDump;
import haxe.io.Bytes;
import haxe.macro.Context;
import haxe.macro.Expr;
#end

/**
 * Compile-time checks of `HaxeDependencies.scan`, the one-pass reader of
 * Haxe's module dependency lists (genes-f8vc.14.35).
 *
 * Why it matters: the `module-may-leave` rule of a module request counts a
 * module as staying through the lines of these lists. Haxe writes them in
 * text mode, so on Windows each line ends with `\r\n` and a path uses `\`.
 * A reader that misses an entry gives no edge (every request is refused);
 * a reader that merges or splits entries could count a file once that Haxe
 * lists twice, which the rule relies on to skip modules made by macros.
 *
 * Cases: Unix lines, with a dependency listed twice and an entry that is
 * not wanted; Windows lines read as Windows (separators become `/`) and as
 * another system (only the `\r` is dropped); a file that is an entry twice;
 * a last line without `\n`.
 *
 * `test.hxml` runs this probe, so `yarn test` fails when a case fails.
 */
class HaxeDependenciesProbe {
  public static macro function validate(): Expr {
    same('/p/mr/A.hx:\n\t/p/mr/B.hx\n\t/p/mr/B.hx\n/p/mr/C.hx:\n\t/p/mr/A.hx\n',
      ['/p/mr/A.hx'], false,
      'entries /p/mr/A.hx=1 /p/mr/C.hx=1 | /p/mr/A.hx: /p/mr/B.hx /p/mr/B.hx',
      'Unix lines, one wanted entry');
    same('C:\\p\\mr\\A.hx:\r\n\tC:\\p\\mr\\B.hx\r\n', ['C:/p/mr/A.hx'], true,
      'entries C:/p/mr/A.hx=1 | C:/p/mr/A.hx: C:/p/mr/B.hx',
      'Windows lines read on Windows');
    same('C:\\p\\mr\\A.hx:\r\n\tC:\\p\\mr\\B.hx\r\n', ['C:\\p\\mr\\A.hx'],
      false, 'entries C:\\p\\mr\\A.hx=1 | C:\\p\\mr\\A.hx: C:\\p\\mr\\B.hx',
      'Windows lines read on another system keep their separators');
    same('/p/mr/A.hx:\n\t/p/mr/B.hx\n/p/mr/A.hx:\n', null, false,
      'entries /p/mr/A.hx=2 | /p/mr/A.hx: /p/mr/B.hx | /p/mr/A.hx:',
      'a file that is an entry twice');
    same('/p/mr/A.hx:\n\t/p/mr/B.hx', null, false,
      'entries /p/mr/A.hx=1 | /p/mr/A.hx: /p/mr/B.hx',
      'a last line without a line end');
    // Incremental Bytes index parity against from-scratch `scan` across all
    // boundary edits (genes-f8vc.14.30).
    checkIncrementalParity();
    return macro null;
  }

  #if macro
  static function canonicalScan(text: String, windows: Bool): String {
    final scanned = HaxeDependencies.scan(text, null, windows);
    final names = [for (file in scanned.entries.keys()) file];
    names.sort((left, right) -> left < right ? -1 : left > right ? 1 : 0);
    final parts = [
      'entries ' +
      [for (file in names) '$file=${scanned.entries.get(file)}'].join(' ')
    ];
    for (block in scanned.blocks) {
      final counts = new Map<String, Int>();
      final order: Array<String> = [];
      for (line in block.lines) {
        final prev = counts.get(line);
        if (prev == null) {
          counts.set(line, 1);
          order.push(line);
        } else {
          counts.set(line, prev + 1);
        }
      }
      final rendered = [for (line in order) '$line*${counts.get(line)}'].join(' ');
      parts.push(StringTools.trim('${block.file}: $rendered'));
    }
    return parts.join(' | ');
  }

  static function canonicalIndexed(indexed: IndexedDump, windows: Bool,
      withLines: Bool): String {
    final names = [for (file in indexed.entries.keys()) file];
    names.sort((left, right) -> left < right ? -1 : left > right ? 1 : 0);
    final parts = [
      'entries ' +
      [for (file in names) '$file=${indexed.entries.get(file)}'].join(' ')
    ];
    for (block in indexed.blocks) {
      final lc = withLines ? (block.lineCounts ?? []) : HaxeDependencies.parseBlockLines(indexed.bytes,
        block, windows);
      final rendered = [for (item in lc) '${item.line}*${item.count}'].join(' ');
      parts.push(StringTools.trim('${block.file}: $rendered'));
    }
    return parts.join(' | ');
  }

  static function checkIncrementalParity(): Void {
    final base = '/p/mr/A.hx:\n\t/p/mr/B.hx\n\t/p/mr/B.hx\n'
      + '/p/mr/C.hx:\n\t/p/mr/A.hx\n'
      + '/p/mr/D.hx:\n\t/p/mr/C.hx\n';
    final sequence: Array<{label: String, text: String, windows: Bool}> = [
      {label: 'initial base', text: base, windows: false},
      {label: 'identical bytes', text: base, windows: false},
      {
        label: 'append tab line at end of block 0 (boundary check)',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\n\t/p/mr/B.hx\n\t/p/mr/Extra.hx\n' +
        '/p/mr/C.hx:\n\t/p/mr/A.hx\n' + '/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {
        label: 'edit middle block and grow',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\n\t/p/mr/B.hx\n\t/p/mr/Extra.hx\n' +
        '/p/mr/C.hx:\n\t/p/mr/A.hx\n\t/p/mr/Z.hx\n' +
        '/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {
        label: 'delete middle block',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\n\t/p/mr/B.hx\n\t/p/mr/Extra.hx\n' +
        '/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {
        label: 'prepend orphan tab line before first header',
        text: '\t/p/mr/Orphan.hx\n/p/mr/A.hx:\n\t/p/mr/B.hx\n/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {
        label: 'prepend non-newline prefix merging into first header',
        text: '/x/p/mr/A.hx:\n\t/p/mr/B.hx\n/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {
        label: 'duplicate headers and tab line ending in colon',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\n\t/p/mr/Colon:\n\t/p/mr/C.hx\n/p/mr/A.hx:\n\t/p/mr/D.hx\n',
        windows: false
      },
      {
        label: 'garbage line stops block and trailing header without newline',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\ngarbage\n\t/p/mr/Ignored.hx\n/p/mr/Tail.hx:',
        windows: false
      },
      {
        label: 'append tab line after missing-newline EOF',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\ngarbage\n\t/p/mr/Ignored.hx\n/p/mr/Tail.hx:\n\t/p/mr/NowDep.hx',
        windows: false
      },
      {
        label: 'non-ASCII UTF-8 paths',
        text: '/p/café/A.hx:\n\t/p/café/B.hx\n/p/café/C.hx:\n\t/p/café/A.hx\n',
        windows: false
      },
      {
        label: 'non-ASCII UTF-8 edit middle block',
        text: '/p/café/A.hx:\n\t/p/café/B.hx\n\t/p/café/Ñ.hx\n/p/café/C.hx:\n\t/p/café/A.hx\n',
        windows: false
      },
      {
        label: 'Windows CRLF and backslashes',
        text: 'C:\\p\\mr\\A.hx:\r\n\tC:\\p\\mr\\B.hx\r\nC:\\p\\mr\\C.hx:\r\n\tC:\\p\\mr\\A.hx\r\n',
        windows: true
      },
      {
        label: 'Windows CRLF edit middle',
        text: 'C:\\p\\mr\\A.hx:\r\n\tC:\\p\\mr\\B.hx\r\n\tC:\\p\\mr\\X.hx\r\nC:\\p\\mr\\C.hx:\r\n\tC:\\p\\mr\\A.hx\r\n',
        windows: true
      },
      {
        label: 'mid-dump header colon deletion stops block',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\n/p/mr/C.hx:\n\t/p/mr/A.hx\n/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {
        label: 'mid-dump header colon removed',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\n/p/mr/C.hx\n\t/p/mr/A.hx\n/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {
        label: 'restore C header before suffix boundary tests',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\n/p/mr/C.hx:\n\t/p/mr/A.hx\n/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {
        label: 'newline deleted before suffix header merges into tab line',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx/p/mr/C.hx:\n\t/p/mr/A.hx\n/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {
        label: 'restore C header before tab insertion test',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\n/p/mr/C.hx:\n\t/p/mr/A.hx\n/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {
        label: 'tab inserted before suffix header converts header to dep line',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\n\t/p/mr/C.hx:\n\t/p/mr/A.hx\n/p/mr/D.hx:\n\t/p/mr/C.hx\n',
        windows: false
      },
      {label: 'empty dump', text: '', windows: false},
      {
        label: 'empty dump to non-empty recovery',
        text: '/p/mr/A.hx:\n\t/p/mr/B.hx\n/p/mr/C.hx:\n\t/p/mr/A.hx\n',
        windows: false
      }
    ];
    for (withLines in [true, false]) {
      var prev: Null<IndexedDump> = null;
      for (step in sequence) {
        final bytes = Bytes.ofString(step.text);
        final updated = HaxeDependencies.updateIndexedDump(prev, bytes,
          step.windows, withLines);
        final fresh = HaxeDependencies.scanBytes(bytes, step.windows,
          withLines);
        final expected = canonicalScan(step.text, step.windows);
        final gotUpdated = canonicalIndexed(updated, step.windows, withLines);
        final gotFresh = canonicalIndexed(fresh, step.windows, withLines);
        if (gotUpdated != expected)
          Context.fatalError('HaxeDependenciesProbe: incremental (${step.label}, withLines=$withLines) '
            + 'expected "$expected", found "$gotUpdated"',
            Context.currentPos());
        if (gotFresh != expected)
          Context.fatalError('HaxeDependenciesProbe: scanBytes (${step.label}, withLines=$withLines) '
            + 'expected "$expected", found "$gotFresh"',
            Context.currentPos());
        prev = updated;
      }
    }
  }

  static function same(text: String, wanted: Null<Array<String>>,
      windows: Bool, expected: String, label: String): Void {
    final scanned = HaxeDependencies.scan(text,
      wanted == null ? null : [for (file in wanted) file => true], windows);
    final names = [for (file in scanned.entries.keys()) file];
    names.sort((left, right) -> left < right ? -1 : left > right ? 1 : 0);
    final parts = [
      'entries ' +
      [for (file in names) '$file=${scanned.entries.get(file)}'].join(' ')
    ];
    for (block in scanned.blocks)
      parts.push(StringTools.trim('${block.file}: ${block.lines.join(' ')}'));
    final found = parts.join(' | ');
    if (found != expected)
      Context.fatalError('HaxeDependenciesProbe: $label: expected "$expected", found "$found"',
        Context.currentPos());
  }
  #end
}

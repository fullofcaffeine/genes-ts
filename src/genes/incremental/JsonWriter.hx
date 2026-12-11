package genes.incremental;

#if macro
import genes.incremental.GenerationChangeSet.AfterTypingReport;
import genes.incremental.GenerationChangeSet.PassTime;
import genes.incremental.IncrementalShadow.ShadowAuditReport;
import genes.incremental.IncrementalShadow.ShadowMismatch;
import genes.incremental.IncrementalShadow.ShadowModuleReport;
import genes.incremental.IncrementalShadow.ShadowOverhead;
import genes.incremental.IncrementalShadow.ShadowReport;
import genes.incremental.IncrementalShadow.ShadowStageReport;
import genes.incremental.IncrementalShadow.ShadowWalkReport;
import genes.incremental.KeptRecords.KeepRejectCounts;
import genes.incremental.KeptRecords.KeepRejectExample;
import genes.incremental.KeptRecords.KeptRecordsReport;
import genes.incremental.ModuleRequest.ModuleRecordsReport;
import genes.incremental.ModuleRequest.ModuleRequestReport;
import genes.incremental.RequestMeasure.RequestMeasureReport;
import genes.incremental.RequestMeasure.RequestPhaseMeasure;
import genes.incremental.RequestMeasure.RequestWorkCounts;

/**
 * Direct typed JSON serializer for hot incremental reports and cache facts.
 *
 * Why: `haxe.Json.stringify` runs the pure-Haxe `haxe.format.JsonPrinter`
 * inside the OCaml eval interpreter, reflecting every anonymous structure
 * field (`Reflect.fields`, `Type.typeof`), quoting strings character by
 * character, and calling `StringTools.lpad` on every indented line. Serializing
 * `AfterTypingReport` (written twice per request), `ShadowReport`,
 * `ModuleRequestReport`, `ModuleRecordsReport`, and `CacheFacts` with typed
 * `StringBuf` helpers eliminates that reflection and per-line indent
 * allocation while emitting RFC-8259 JSON identical to `haxe.Json.stringify`.
 */
class JsonWriter {
  static final INDENT_1 = [
    '',
    ' ',
    '  ',
    '   ',
    '    ',
    '     ',
    '      ',
    '       ',
    '        ',
    '         ',
    '          '
  ];

  static final INDENT_2 = [
    '',
    '  ',
    '    ',
    '      ',
    '        ',
    '          ',
    '            ',
    '              ',
    '                ',
    '                  ',
    '                    '
  ];

  /** Appends an RFC-8259 JSON-encoded string to `buf`. */
  public static function addString(buf: StringBuf, value: String): Void {
    final len = value.length;
    var index = 0;
    var start = 0;
    var needsEscape = false;
    while (index < len) {
      final code = StringTools.fastCodeAt(value, index);
      if (code < 0x20 || code == 34 || code == 92) {
        needsEscape = true;
        break;
      }
      index++;
    }
    if (!needsEscape) {
      buf.add('"');
      buf.add(value);
      buf.add('"');
      return;
    }
    buf.add('"');
    while (index < len) {
      final code = StringTools.fastCodeAt(value, index);
      if (code < 0x20 || code == 34 || code == 92) {
        if (index > start)
          buf.addSub(value, start, index - start);
        switch code {
          case 34:
            buf.add('\\"');
          case 92:
            buf.add('\\\\');
          case 10:
            buf.add('\\n');
          case 13:
            buf.add('\\r');
          case 9:
            buf.add('\\t');
          case 8:
            buf.add('\\b');
          case 12:
            buf.add('\\f');
          default:
            buf.add('\\u00');
            buf.add(StringTools.hex(code, 2).toLowerCase());
        }
        start = index + 1;
      }
      index++;
    }
    if (start < len)
      buf.addSub(value, start, len - start);
    buf.add('"');
  }

  /** Appends `null` or an RFC-8259 JSON-encoded string to `buf`. */
  public static inline function addNullableString(buf: StringBuf,
      value: Null<String>): Void {
    if (value == null)
      buf.add('null');
    else
      addString(buf, value);
  }

  /** Appends a finite JSON number, or `null` for `NaN`/`Infinity`. */
  public static inline function addFloat(buf: StringBuf, value: Float): Void {
    if (Math.isFinite(value))
      buf.add(value);
    else
      buf.add('null');
  }

  /** Appends a JSON boolean literal. */
  public static inline function addBool(buf: StringBuf, value: Bool): Void {
    buf.add(value ? 'true' : 'false');
  }

  /** Appends a compact JSON array of strings without whitespace. */
  public static function addCompactStringArray(buf: StringBuf,
      items: Array<String>): Void {
    buf.add('[');
    for (index in 0...items.length) {
      if (index > 0)
        buf.add(',');
      addString(buf, items[index]);
    }
    buf.add(']');
  }

  /** Serializes `AfterTypingReport` with 1-space indentation and trailing newline. */
  public static function encodeAfterTypingReport(report: AfterTypingReport): String {
    final buf = new StringBuf();
    buf.add('{\n');
    addIntField(buf, INDENT_1, 1, 'format', report.format, true);
    addIntField(buf, INDENT_1, 1, 'request', report.request, false);
    addStringField(buf, INDENT_1, 1, 'nonce', report.nonce, false);
    addStringField(buf, INDENT_1, 1, 'mode', report.mode, false);
    addNullableStringField(buf, INDENT_1, 1, 'reason', report.reason, false);
    addStringField(buf, INDENT_1, 1, 'session', report.session, false);
    addIntField(buf, INDENT_1, 1, 'droppedRecords', report.droppedRecords,
      false);
    addIntField(buf, INDENT_1, 1, 'declarations', report.declarations, false);
    addIntField(buf, INDENT_1, 1, 'classes', report.classes, false);
    addIntField(buf, INDENT_1, 1, 'typedAgain', report.typedAgain, false);
    addIntField(buf, INDENT_1, 1, 'arrivedStamped', report.arrivedStamped,
      false);
    addIntField(buf, INDENT_1, 1, 'foreignStamps', report.foreignStamps, false);
    addFieldName(buf, INDENT_1, 1, 'typedAgainModules', false);
    addStringArray(buf, INDENT_1, 1, report.typedAgainModules);
    addIntField(buf, INDENT_1, 1, 'typedAgainModuleCount',
      report.typedAgainModuleCount, false);
    addFloatField(buf, INDENT_1, 1, 'stampMs', report.stampMs, false);
    addFloatField(buf, INDENT_1, 1, 'sessionKeyMs', report.sessionKeyMs, false);
    addFloatField(buf, INDENT_1, 1, 'memberListMs', report.memberListMs, false);
    addFloatField(buf, INDENT_1, 1, 'walkMs', report.walkMs, false);
    addIntField(buf, INDENT_1, 1, 'keptBodyReads', report.keptBodyReads, false);
    addFieldName(buf, INDENT_1, 1, 'passTimes', false);
    addPassTimes(buf, INDENT_1, 1, report.passTimes);
    addBoolField(buf, INDENT_1, 1, 'passesComplete', report.passesComplete,
      false);
    addFieldName(buf, INDENT_1, 1, 'passes', false);
    addKeptRecordsReports(buf, INDENT_1, 1, report.passes);
    buf.add('\n}\n');
    return buf.toString();
  }

  /** Serializes `ShadowReport` with 2-space indentation and trailing newline. */
  public static function encodeShadowReport(report: ShadowReport): String {
    final buf = new StringBuf();
    buf.add('{\n');
    addIntField(buf, INDENT_2, 1, 'format', report.format, true);
    addIntField(buf, INDENT_2, 1, 'request', report.request, false);
    addStringField(buf, INDENT_2, 1, 'mode', report.mode, false);
    addStringField(buf, INDENT_2, 1, 'result', report.result, false);
    addNullableStringField(buf, INDENT_2, 1, 'reason', report.reason, false);
    addNullableStringField(buf, INDENT_2, 1, 'refusal', report.refusal, false);
    addBoolField(buf, INDENT_2, 1, 'committed', report.committed, false);
    addIntField(buf, INDENT_2, 1, 'typedAgain', report.typedAgain, false);
    addFieldName(buf, INDENT_2, 1, 'typedAgainModules', false);
    addStringArray(buf, INDENT_2, 1, report.typedAgainModules);
    addIntField(buf, INDENT_2, 1, 'emitted', report.emitted, false);
    addIntField(buf, INDENT_2, 1, 'clean', report.clean, false);
    addIntField(buf, INDENT_2, 1, 'dirty', report.dirty, false);
    addIntField(buf, INDENT_2, 1, 'replayable', report.replayable, false);
    addIntField(buf, INDENT_2, 1, 'replayed', report.replayed, false);
    addIntField(buf, INDENT_2, 1, 'replayedFiles', report.replayedFiles, false);
    addIntField(buf, INDENT_2, 1, 'replayedBodyReads',
      report.replayedBodyReads, false);
    addIntField(buf, INDENT_2, 1, 'skippedCleanModules',
      report.skippedCleanModules, false);
    addIntField(buf, INDENT_2, 1, 'replayedModulesBuilt',
      report.replayedModulesBuilt, false);
    addNullableStringField(buf, INDENT_2, 1, 'planFallback',
      report.planFallback, false);
    addIntField(buf, INDENT_2, 1, 'sameObjectFailures',
      report.sameObjectFailures, false);
    addFieldName(buf, INDENT_2, 1, 'dirtyReasons', false);
    addStringArray(buf, INDENT_2, 1, report.dirtyReasons);
    addFieldName(buf, INDENT_2, 1, 'mismatches', false);
    addShadowMismatches(buf, INDENT_2, 1, report.mismatches);
    addIntField(buf, INDENT_2, 1, 'fallbackLookups', report.fallbackLookups,
      false);
    addFieldName(buf, INDENT_2, 1, 'fallbackLookupModules', false);
    addStringArray(buf, INDENT_2, 1, report.fallbackLookupModules);
    addFieldName(buf, INDENT_2, 1, 'unattributedReads', false);
    addStringArray(buf, INDENT_2, 1, report.unattributedReads);
    addBoolField(buf, INDENT_2, 1, 'reservedNamesChanged',
      report.reservedNamesChanged, false);
    addIntField(buf, INDENT_2, 1, 'printWarnings', report.printWarnings, false);
    addIntField(buf, INDENT_2, 1, 'haxePrinterModules',
      report.haxePrinterModules, false);
    addFieldName(buf, INDENT_2, 1, 'haxePrinterModuleNames', false);
    addStringArray(buf, INDENT_2, 1, report.haxePrinterModuleNames);
    addFloatField(buf, INDENT_2, 1, 'generationMs', report.generationMs, false);
    addFloatField(buf, INDENT_2, 1, 'cleanPlanMs', report.cleanPlanMs, false);
    addFloatField(buf, INDENT_2, 1, 'cleanEmitMs', report.cleanEmitMs, false);
    addFloatField(buf, INDENT_2, 1, 'replayMs', report.replayMs, false);
    addFloatField(buf, INDENT_2, 1, 'projectedGenerationMs',
      report.projectedGenerationMs, false);
    addIntField(buf, INDENT_2, 1, 'cacheBytes', report.cacheBytes, false);
    addIntField(buf, INDENT_2, 1, 'cacheAnswerBytes', report.cacheAnswerBytes,
      false);
    addIntField(buf, INDENT_2, 1, 'cacheEntries', report.cacheEntries, false);
    addBoolField(buf, INDENT_2, 1, 'cacheStored', report.cacheStored, false);
    addFieldName(buf, INDENT_2, 1, 'stages', false);
    addShadowStages(buf, INDENT_2, 1, report.stages);
    addFieldName(buf, INDENT_2, 1, 'overhead', false);
    addShadowOverhead(buf, INDENT_2, 1, report.overhead);
    addFieldName(buf, INDENT_2, 1, 'walk', false);
    addShadowWalk(buf, INDENT_2, 1, report.walk);
    addFieldName(buf, INDENT_2, 1, 'audit', false);
    addShadowAudit(buf, INDENT_2, 1, report.audit);
    addFieldName(buf, INDENT_2, 1, 'modules', false);
    addShadowModules(buf, INDENT_2, 1, report.modules);
    addFieldName(buf, INDENT_2, 1, 'measure', false);
    addRequestMeasure(buf, INDENT_2, 1, report.measure);
    buf.add('\n}\n');
    return buf.toString();
  }

  /** Serializes `ModuleRequestReport` with 2-space indentation and trailing newline. */
  public static function encodeModuleRequestReport(report: ModuleRequestReport): String {
    final buf = new StringBuf();
    buf.add('{\n');
    addIntField(buf, INDENT_2, 1, 'format', report.format, true);
    addStringField(buf, INDENT_2, 1, 'kind', report.kind, false);
    addStringField(buf, INDENT_2, 1, 'module', report.module, false);
    addStringField(buf, INDENT_2, 1, 'result', report.result, false);
    addNullableStringField(buf, INDENT_2, 1, 'refusal', report.refusal, false);
    addNullableStringField(buf, INDENT_2, 1, 'reason', report.reason, false);
    addFieldName(buf, INDENT_2, 1, 'typedAgainModules', false);
    addStringArray(buf, INDENT_2, 1, report.typedAgainModules);
    addFieldName(buf, INDENT_2, 1, 'files', false);
    addStringArray(buf, INDENT_2, 1, report.files);
    addIntField(buf, INDENT_2, 1, 'kept', report.kept, false);
    addFloatField(buf, INDENT_2, 1, 'generationMs', report.generationMs, false);
    addFloatField(buf, INDENT_2, 1, 'checkMs', report.checkMs, false);
    addFloatField(buf, INDENT_2, 1, 'rootMs', report.rootMs, false);
    addFloatField(buf, INDENT_2, 1, 'profileMs', report.profileMs, false);
    addFloatField(buf, INDENT_2, 1, 'dependencyListMs',
      report.dependencyListMs, false);
    addIntField(buf, INDENT_2, 1, 'newMacroStateModules',
      report.newMacroStateModules, false);
    addFloatField(buf, INDENT_2, 1, 'digestMs', report.digestMs, false);
    addFieldName(buf, INDENT_2, 1, 'hashedSources', false);
    addStringArray(buf, INDENT_2, 1, report.hashedSources);
    addIntField(buf, INDENT_2, 1, 'trustedSources', report.trustedSources,
      false);
    addIntField(buf, INDENT_2, 1, 'trustedIncludes', report.trustedIncludes,
      false);
    addIntField(buf, INDENT_2, 1, 'walkedIncludes', report.walkedIncludes,
      false);
    addStringField(buf, INDENT_2, 1, 'records', report.records, false);
    addFieldName(buf, INDENT_2, 1, 'measure', false);
    addRequestMeasure(buf, INDENT_2, 1, report.measure);
    buf.add('\n}\n');
    return buf.toString();
  }

  /** Serializes `ModuleRecordsReport` with 2-space indentation and trailing newline. */
  public static function encodeModuleRecordsReport(report: ModuleRecordsReport): String {
    final buf = new StringBuf();
    buf.add('{\n');
    addIntField(buf, INDENT_2, 1, 'format', report.format, true);
    addBoolField(buf, INDENT_2, 1, 'stored', report.stored, false);
    addNullableStringField(buf, INDENT_2, 1, 'reason', report.reason, false);
    addIntField(buf, INDENT_2, 1, 'modules', report.modules, false);
    addIntField(buf, INDENT_2, 1, 'walked', report.walked, false);
    addIntField(buf, INDENT_2, 1, 'shapes', report.shapes, false);
    addFloatField(buf, INDENT_2, 1, 'shapeMs', report.shapeMs, false);
    addFloatField(buf, INDENT_2, 1, 'recordMs', report.recordMs, false);
    addFloatField(buf, INDENT_2, 1, 'digestMs', report.digestMs, false);
    addFloatField(buf, INDENT_2, 1, 'factsMs', report.factsMs, false);
    addFloatField(buf, INDENT_2, 1, 'profileMs', report.profileMs, false);
    addFloatField(buf, INDENT_2, 1, 'dependencyListMs',
      report.dependencyListMs, false);
    addIntField(buf, INDENT_2, 1, 'newMacroStateModules',
      report.newMacroStateModules, false);
    addIntField(buf, INDENT_2, 1, 'advanced', report.advanced, false);
    addStringField(buf, INDENT_2, 1, 'advancedCheck', report.advancedCheck,
      false);
    addFieldName(buf, INDENT_2, 1, 'measure', false);
    addRequestMeasure(buf, INDENT_2, 1, report.measure);
    buf.add('\n}\n');
    return buf.toString();
  }

  static inline function indentAt(table: Array<String>, depth: Int): String {
    return depth < table.length ? table[depth] : extendIndent(table, depth);
  }

  static function extendIndent(table: Array<String>, depth: Int): String {
    final unit = table[1];
    final buf = new StringBuf();
    for (_ in 0...depth)
      buf.add(unit);
    return buf.toString();
  }

  static inline function addFieldName(buf: StringBuf, table: Array<String>,
      depth: Int, name: String, first: Bool): Void {
    if (!first)
      buf.add(',\n');
    buf.add(indentAt(table, depth));
    buf.add('"');
    buf.add(name);
    buf.add('": ');
  }

  static inline function addIntField(buf: StringBuf, table: Array<String>,
      depth: Int, name: String, value: Int, first: Bool): Void {
    addFieldName(buf, table, depth, name, first);
    buf.add(value);
  }

  static inline function addFloatField(buf: StringBuf, table: Array<String>,
      depth: Int, name: String, value: Float, first: Bool): Void {
    addFieldName(buf, table, depth, name, first);
    addFloat(buf, value);
  }

  static inline function addBoolField(buf: StringBuf, table: Array<String>,
      depth: Int, name: String, value: Bool, first: Bool): Void {
    addFieldName(buf, table, depth, name, first);
    addBool(buf, value);
  }

  static inline function addStringField(buf: StringBuf, table: Array<String>,
      depth: Int, name: String, value: String, first: Bool): Void {
    addFieldName(buf, table, depth, name, first);
    addString(buf, value);
  }

  static inline function addNullableStringField(buf: StringBuf,
      table: Array<String>, depth: Int, name: String, value: Null<String>,
      first: Bool): Void {
    addFieldName(buf, table, depth, name, first);
    addNullableString(buf, value);
  }

  static function addStringArray(buf: StringBuf, table: Array<String>,
      depth: Int, items: Array<String>): Void {
    if (items.length == 0) {
      buf.add('[]');
      return;
    }
    final innerIndent = indentAt(table, depth + 1);
    buf.add('[\n');
    for (index in 0...items.length) {
      if (index > 0)
        buf.add(',\n');
      buf.add(innerIndent);
      addString(buf, items[index]);
    }
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add(']');
  }

  static function addPassTimes(buf: StringBuf, table: Array<String>,
      depth: Int, items: Array<PassTime>): Void {
    if (items.length == 0) {
      buf.add('[]');
      return;
    }
    final itemIndent = indentAt(table, depth + 1);
    final fieldDepth = depth + 2;
    buf.add('[\n');
    for (index in 0...items.length) {
      final item = items[index];
      if (index > 0)
        buf.add(',\n');
      buf.add(itemIndent);
      buf.add('{\n');
      addStringField(buf, table, fieldDepth, 'pass', item.pass, true);
      addFloatField(buf, table, fieldDepth, 'classMs', item.classMs, false);
      addFloatField(buf, table, fieldDepth, 'declarationsMs',
        item.declarationsMs, false);
      buf.add('\n');
      buf.add(itemIndent);
      buf.add('}');
    }
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add(']');
  }

  static function addKeepRejectCounts(buf: StringBuf, table: Array<String>,
      depth: Int, counts: KeepRejectCounts): Void {
    final fieldDepth = depth + 1;
    buf.add('{\n');
    addIntField(buf, table, fieldDepth, 'noRecord', counts.noRecord, true);
    addIntField(buf, table, fieldDepth, 'typedAgain', counts.typedAgain, false);
    addIntField(buf, table, fieldDepth, 'stampNamesOtherDeclaration',
      counts.stampNamesOtherDeclaration, false);
    addIntField(buf, table, fieldDepth, 'stampDiffers', counts.stampDiffers,
      false);
    addIntField(buf, table, fieldDepth, 'otherObject', counts.otherObject,
      false);
    addIntField(buf, table, fieldDepth, 'membersChanged',
      counts.membersChanged, false);
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add('}');
  }

  static function addKeepRejectExamples(buf: StringBuf, table: Array<String>,
      depth: Int, items: Array<KeepRejectExample>): Void {
    if (items.length == 0) {
      buf.add('[]');
      return;
    }
    final itemIndent = indentAt(table, depth + 1);
    final fieldDepth = depth + 2;
    buf.add('[\n');
    for (index in 0...items.length) {
      final item = items[index];
      if (index > 0)
        buf.add(',\n');
      buf.add(itemIndent);
      buf.add('{\n');
      addStringField(buf, table, fieldDepth, 'key', item.key, true);
      addStringField(buf, table, fieldDepth, 'reason', item.reason, false);
      buf.add('\n');
      buf.add(itemIndent);
      buf.add('}');
    }
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add(']');
  }

  static function addKeptRecordsReports(buf: StringBuf, table: Array<String>,
      depth: Int, items: Array<KeptRecordsReport>): Void {
    if (items.length == 0) {
      buf.add('[]');
      return;
    }
    final itemIndent = indentAt(table, depth + 1);
    final fieldDepth = depth + 2;
    buf.add('[\n');
    for (index in 0...items.length) {
      final item = items[index];
      if (index > 0)
        buf.add(',\n');
      buf.add(itemIndent);
      buf.add('{\n');
      addStringField(buf, table, fieldDepth, 'pass', item.pass, true);
      addIntField(buf, table, fieldDepth, 'records', item.records, false);
      addIntField(buf, table, fieldDepth, 'kept', item.kept, false);
      addIntField(buf, table, fieldDepth, 'rejected', item.rejected, false);
      addFieldName(buf, table, fieldDepth, 'rejectedByReason', false);
      addKeepRejectCounts(buf, table, fieldDepth, item.rejectedByReason);
      addFieldName(buf, table, fieldDepth, 'rejectExamples', false);
      addKeepRejectExamples(buf, table, fieldDepth, item.rejectExamples);
      addIntField(buf, table, fieldDepth, 'skipped', item.skipped, false);
      addIntField(buf, table, fieldDepth, 'worked', item.worked, false);
      addIntField(buf, table, fieldDepth, 'written', item.written, false);
      addFieldName(buf, table, fieldDepth, 'compareFailures', false);
      addStringArray(buf, table, fieldDepth, item.compareFailures);
      addIntField(buf, table, fieldDepth, 'compareFailureCount',
        item.compareFailureCount, false);
      addIntField(buf, table, fieldDepth, 'compareQueries',
        item.compareQueries, false);
      addIntField(buf, table, fieldDepth, 'compareExplained',
        item.compareExplained, false);
      addFieldName(buf, table, fieldDepth, 'compareExplainedExamples', false);
      addStringArray(buf, table, fieldDepth, item.compareExplainedExamples);
      addIntField(buf, table, fieldDepth, 'sameObjectTested',
        item.sameObjectTested, false);
      addFloatField(buf, table, fieldDepth, 'sameObjectMs', item.sameObjectMs,
        false);
      addIntField(buf, table, fieldDepth, 'agedOut', item.agedOut, false);
      addIntField(buf, table, fieldDepth, 'uncommitted', item.uncommitted,
        false);
      addFloatField(buf, table, fieldDepth, 'replayMs', item.replayMs, false);
      addNullableStringField(buf, table, fieldDepth, 'fullWork',
        item.fullWork, false);
      addFloatField(buf, table, fieldDepth, 'decisionMs', item.decisionMs,
        false);
      addFloatField(buf, table, fieldDepth, 'workMs', item.workMs, false);
      buf.add('\n');
      buf.add(itemIndent);
      buf.add('}');
    }
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add(']');
  }

  static function addShadowMismatches(buf: StringBuf, table: Array<String>,
      depth: Int, items: Array<ShadowMismatch>): Void {
    if (items.length == 0) {
      buf.add('[]');
      return;
    }
    final itemIndent = indentAt(table, depth + 1);
    final fieldDepth = depth + 2;
    buf.add('[\n');
    for (index in 0...items.length) {
      final item = items[index];
      if (index > 0)
        buf.add(',\n');
      buf.add(itemIndent);
      buf.add('{\n');
      addStringField(buf, table, fieldDepth, 'module', item.module, true);
      addStringField(buf, table, fieldDepth, 'path', item.path, false);
      addStringField(buf, table, fieldDepth, 'kind', item.kind, false);
      addIntField(buf, table, fieldDepth, 'line', item.line, false);
      addStringField(buf, table, fieldDepth, 'stored', item.stored, false);
      addStringField(buf, table, fieldDepth, 'staged', item.staged, false);
      buf.add('\n');
      buf.add(itemIndent);
      buf.add('}');
    }
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add(']');
  }

  static function addShadowStages(buf: StringBuf, table: Array<String>,
      depth: Int, items: Array<ShadowStageReport>): Void {
    if (items.length == 0) {
      buf.add('[]');
      return;
    }
    final itemIndent = indentAt(table, depth + 1);
    final fieldDepth = depth + 2;
    buf.add('[\n');
    for (index in 0...items.length) {
      final item = items[index];
      if (index > 0)
        buf.add(',\n');
      buf.add(itemIndent);
      buf.add('{\n');
      addStringField(buf, table, fieldDepth, 'stage', item.stage, true);
      addFloatField(buf, table, fieldDepth, 'cleanMs', item.cleanMs, false);
      addFloatField(buf, table, fieldDepth, 'dirtyMs', item.dirtyMs, false);
      addFloatField(buf, table, fieldDepth, 'notEmittedMs', item.notEmittedMs,
        false);
      buf.add('\n');
      buf.add(itemIndent);
      buf.add('}');
    }
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add(']');
  }

  static function addShadowOverhead(buf: StringBuf, table: Array<String>,
      depth: Int, overhead: ShadowOverhead): Void {
    final fieldDepth = depth + 1;
    buf.add('{\n');
    addFloatField(buf, table, fieldDepth, 'changeSetMs', overhead.changeSetMs,
      true);
    addFloatField(buf, table, fieldDepth, 'fingerprintMs',
      overhead.fingerprintMs, false);
    addFloatField(buf, table, fieldDepth, 'decideMs', overhead.decideMs, false);
    addFloatField(buf, table, fieldDepth, 'planMs', overhead.planMs, false);
    addFloatField(buf, table, fieldDepth, 'recordMs', overhead.recordMs, false);
    addFloatField(buf, table, fieldDepth, 'compareMs', overhead.compareMs,
      false);
    addFloatField(buf, table, fieldDepth, 'cacheWriteMs',
      overhead.cacheWriteMs, false);
    addFloatField(buf, table, fieldDepth, 'totalMs', overhead.totalMs, false);
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add('}');
  }

  static function addShadowWalk(buf: StringBuf, table: Array<String>,
      depth: Int, walk: ShadowWalkReport): Void {
    final fieldDepth = depth + 1;
    buf.add('{\n');
    addStringField(buf, table, fieldDepth, 'pass', walk.pass, true);
    addStringField(buf, table, fieldDepth, 'verdict', walk.verdict, false);
    addNullableStringField(buf, table, fieldDepth, 'left', walk.left, false);
    addIntField(buf, table, fieldDepth, 'storedVisits', walk.storedVisits,
      false);
    addIntField(buf, table, fieldDepth, 'liveVisits', walk.liveVisits, false);
    addIntField(buf, table, fieldDepth, 'checkedVisits', walk.checkedVisits,
      false);
    addIntField(buf, table, fieldDepth, 'missing', walk.missing, false);
    addIntField(buf, table, fieldDepth, 'differs', walk.differs, false);
    addIntField(buf, table, fieldDepth, 'stale', walk.stale, false);
    addNullableStringField(buf, table, fieldDepth, 'walksDiffer',
      walk.walksDiffer, false);
    addFloatField(buf, table, fieldDepth, 'storedMs', walk.storedMs, false);
    addFloatField(buf, table, fieldDepth, 'liveMs', walk.liveMs, false);
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add('}');
  }

  static function addShadowAudit(buf: StringBuf, table: Array<String>,
      depth: Int, audit: ShadowAuditReport): Void {
    final fieldDepth = depth + 1;
    buf.add('{\n');
    addIntField(buf, table, fieldDepth, 'modules', audit.modules, true);
    addIntField(buf, table, fieldDepth, 'seed', audit.seed, false);
    addFieldName(buf, table, fieldDepth, 'audited', false);
    addStringArray(buf, table, fieldDepth, audit.audited);
    addFieldName(buf, table, fieldDepth, 'mismatches', false);
    addShadowMismatches(buf, table, fieldDepth, audit.mismatches);
    addFloatField(buf, table, fieldDepth, 'ms', audit.ms, false);
    addBoolField(buf, table, fieldDepth, 'cacheDropped', audit.cacheDropped,
      false);
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add('}');
  }

  static function addShadowModules(buf: StringBuf, table: Array<String>,
      depth: Int, items: Array<ShadowModuleReport>): Void {
    if (items.length == 0) {
      buf.add('[]');
      return;
    }
    final itemIndent = indentAt(table, depth + 1);
    final fieldDepth = depth + 2;
    buf.add('[\n');
    for (index in 0...items.length) {
      final item = items[index];
      if (index > 0)
        buf.add(',\n');
      buf.add(itemIndent);
      buf.add('{\n');
      addStringField(buf, table, fieldDepth, 'module', item.module, true);
      addStringField(buf, table, fieldDepth, 'state', item.state, false);
      addFloatField(buf, table, fieldDepth, 'planMs', item.planMs, false);
      addFloatField(buf, table, fieldDepth, 'emitMs', item.emitMs, false);
      addBoolField(buf, table, fieldDepth, 'usedHaxePrinter',
        item.usedHaxePrinter, false);
      buf.add('\n');
      buf.add(itemIndent);
      buf.add('}');
    }
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add(']');
  }

  static function addRequestMeasure(buf: StringBuf, table: Array<String>,
      depth: Int, measure: Null<RequestMeasureReport>): Void {
    if (measure == null) {
      buf.add('null');
      return;
    }
    final fieldDepth = depth + 1;
    buf.add('{\n');
    addIntField(buf, table, fieldDepth, 'format', measure.format, true);
    addFloatField(buf, table, fieldDepth, 'cpuMs', measure.cpuMs, false);
    addFloatField(buf, table, fieldDepth, 'words', measure.words, false);
    addIntField(buf, table, fieldDepth, 'minorCollections',
      measure.minorCollections, false);
    addFloatField(buf, table, fieldDepth, 'processCpuStartMs',
      measure.processCpuStartMs, false);
    addFloatField(buf, table, fieldDepth, 'processCpuEndMs',
      measure.processCpuEndMs, false);
    addFloatField(buf, table, fieldDepth, 'unnamedCpuMs',
      measure.unnamedCpuMs, false);
    addFieldName(buf, table, fieldDepth, 'work', false);
    addWorkCounts(buf, table, fieldDepth, measure.work);
    addFieldName(buf, table, fieldDepth, 'phases', false);
    addRequestPhases(buf, table, fieldDepth, measure.phases);
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add('}');
  }

  static function addWorkCounts(buf: StringBuf, table: Array<String>,
      depth: Int, work: RequestWorkCounts): Void {
    final fieldDepth = depth + 1;
    buf.add('{\n');
    addIntField(buf, table, fieldDepth, 'afterTypingDeclarations',
      work.afterTypingDeclarations, true);
    addIntField(buf, table, fieldDepth, 'generateDeclarations',
      work.generateDeclarations, false);
    addIntField(buf, table, fieldDepth, 'bodyReads', work.bodyReads, false);
    addIntField(buf, table, fieldDepth, 'bodyFunctions', work.bodyFunctions,
      false);
    addIntField(buf, table, fieldDepth, 'printerNodes', work.printerNodes,
      false);
    addIntField(buf, table, fieldDepth, 'plannerNodes', work.plannerNodes,
      false);
    addIntField(buf, table, fieldDepth, 'factNodes', work.factNodes, false);
    addIntField(buf, table, fieldDepth, 'recordsRead', work.recordsRead, false);
    addIntField(buf, table, fieldDepth, 'recordsWritten', work.recordsWritten,
      false);
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add('}');
  }

  static function addRequestPhases(buf: StringBuf, table: Array<String>,
      depth: Int, phases: Array<RequestPhaseMeasure>): Void {
    if (phases.length == 0) {
      buf.add('[]');
      return;
    }
    final itemIndent = indentAt(table, depth + 1);
    final fieldDepth = depth + 2;
    buf.add('[\n');
    for (index in 0...phases.length) {
      final phase = phases[index];
      if (index > 0)
        buf.add(',\n');
      buf.add(itemIndent);
      buf.add('{\n');
      addStringField(buf, table, fieldDepth, 'name', phase.name, true);
      addIntField(buf, table, fieldDepth, 'calls', phase.calls, false);
      addFloatField(buf, table, fieldDepth, 'cpuMs', phase.cpuMs, false);
      addFloatField(buf, table, fieldDepth, 'words', phase.words, false);
      addFieldName(buf, table, fieldDepth, 'work', false);
      addWorkCounts(buf, table, fieldDepth, phase.work);
      buf.add('\n');
      buf.add(itemIndent);
      buf.add('}');
    }
    buf.add('\n');
    buf.add(indentAt(table, depth));
    buf.add(']');
  }
}
#end

package genes;

#if macro
import haxe.macro.Type;
import genes.incremental.ModuleFingerprint;

/**
 * The kinds of declaration that the reachability walk tells apart when it
 * reads the target of a dependency edge (`WalkTarget.inputsOf`).
 */
enum abstract StepTargetKind(String) to String {
  /** A class or an interface. */
  var ClassTarget = 'class';

  /** A class that stands for a type parameter; the walk takes no step to it. */
  var TypeParameterTarget = 'type-parameter';

  var EnumTarget = 'enum';
  var TypedefTarget = 'typedef';

  /** An abstract; it never owns an emitted member, so the walk takes no step to it. */
  var AbstractTarget = 'abstract';
}

/**
 * Every fact of the target of a dependency edge that the reachability walk
 * (`Generator.expandReachability`) reads before it takes a step, and the
 * metadata that the dependency plan of the visiting module reads.
 *
 * Why: the live walk decides from these facts alone (`takesStep`), and the
 * walk with stored edges of Stage 3, slice S2 records their text
 * (`inputsText`) for each step and compares it before it takes a stored step
 * (`IncrementalShadow.checkStoredTarget`). An after-typing macro can change
 * some of them without a new stamp. Example: `exclude()` on an enum makes it
 * extern, and `@:ts.type("string")` on a class removes the edges of modules
 * that name it only in a type position. Because the walk reads a target only
 * through `inputsOf`, a fact that the walk starts to read is a field here,
 * and so it is in the recorded text too. The common mistake this prevents:
 * a check that compares fewer facts than the walk reads, which keeps a stale
 * step.
 *
 * Not here: the step's second member name (`WalkStep.typeName`). The walk
 * reads it only while it takes the step, and the step records it or finds
 * the declaration again under a stamp check
 * (`IncrementalShadow.resolveStoredStep`).
 */
typedef StepInputs = {
  final kind: StepTargetKind;
  final isExtern: Bool;

  /** The module that owns the declaration; `null` or empty is an error of the walk. */
  final module: Null<String>;

  final name: String;

  /** The metadata, read as text only by `inputsText`. */
  final meta: MetaAccess;
}

/**
 * Returns the facts that the walk reads from the declaration `type`. It
 * reads nothing else, and changes nothing.
 */
function inputsOf(type: ModuleType): StepInputs {
  return switch type {
    case TClassDecl(ref):
      final cls = ref.get();
      {
        kind: cls.kind.match(KTypeParameter(_)) ? TypeParameterTarget : ClassTarget,
        isExtern: cls.isExtern,
        module: cls.module,
        name: cls.name,
        meta: cls.meta
      };
    case TEnumDecl(ref):
      final enm = ref.get();
      {
        kind: EnumTarget,
        isExtern: enm.isExtern,
        module: enm.module,
        name: enm.name,
        meta: enm.meta
      };
    case TTypeDecl(ref):
      final def = ref.get();
      {
        kind: TypedefTarget,
        isExtern: def.isExtern,
        module: def.module,
        name: def.name,
        meta: def.meta
      };
    case TAbstract(ref):
      final abs = ref.get();
      {
        kind: AbstractTarget,
        isExtern: abs.isExtern,
        module: abs.module,
        name: abs.name,
        meta: abs.meta
      };
  }
}

/**
 * Returns true when the walk takes a step to a target with these facts:
 * not an abstract or a type parameter, not extern, and not in `StdTypes`.
 * Example: an enum that a macro excluded is extern, so no step goes to it.
 */
function takesStep(inputs: StepInputs): Bool {
  return switch inputs.kind {
    case AbstractTarget | TypeParameterTarget: false;
    case ClassTarget | EnumTarget | TypedefTarget: !inputs.isExtern && inputs.module != 'StdTypes';
  }
}

/**
 * Returns the text of every field of `inputs`, the metadata as
 * `ModuleFingerprint.metaText`. Example:
 * `enum inc.ExclOwner.ExclEarly` for a plain enum, and
 * `enum extern inc.ExclOwner.ExclEarly` after `exclude()`. The walk records
 * this text for each step, and the walk with stored edges compares it.
 */
function inputsText(inputs: StepInputs): String {
  return formatInputsText(inputs.kind, inputs.isExtern, inputs.module,
    inputs.name, inputs.meta);
}

/** Formats `inputsText` directly for an already-unwrapped `ClassType`. */
function classInputsText(cls: ClassType, ?metaText: Null<String>): String {
  return
    formatInputsText(cls.kind.match(KTypeParameter(_)) ? TypeParameterTarget : ClassTarget,
    cls.isExtern, cls.module, cls.name, cls.meta, metaText);
}

/** Formats `inputsText` directly for an already-unwrapped `EnumType`. */
function enumInputsText(enm: EnumType, ?metaText: Null<String>): String {
  return formatInputsText(EnumTarget, enm.isExtern, enm.module, enm.name,
    enm.meta, metaText);
}

/** Formats `inputsText` directly for an already-unwrapped `DefType`. */
function typedefInputsText(def: DefType, ?metaText: Null<String>): String {
  return formatInputsText(TypedefTarget, def.isExtern, def.module, def.name,
    def.meta, metaText);
}

/** Formats `inputsText` directly for an already-unwrapped `AbstractType`. */
function abstractInputsText(abs: AbstractType,
    ?metaText: Null<String>): String {
  return formatInputsText(AbstractTarget, abs.isExtern, abs.module, abs.name,
    abs.meta, metaText);
}

function formatInputsText(kind: StepTargetKind, isExtern: Bool,
    module: Null<String>, name: String, meta: MetaAccess,
    ?precomputedMeta: Null<String>): String {
  final metaPart = precomputedMeta != null ? precomputedMeta : ModuleFingerprint.metaText(meta);
  return '$kind'
    + (isExtern ? ' extern' : '')
    + ' '
    + '$module.$name'
    + metaPart;
}
#end

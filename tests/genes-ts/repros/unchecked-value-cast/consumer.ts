import {
  BaseSender,
  ChildTarget,
  ContravariantHandler,
  MutableHolder,
  ParentTarget,
  UncheckedCastProbe,
  UncheckedCastTarget
} from "./out/typescript/UncheckedCastProbe.js";
import {
  directCastToCrossTarget,
  directCastVal
} from "./out/typescript/UncheckedCastDirect.js";
import {
  directOnlyCastList,
  directOnlyCastVal
} from "./out/typescript/UncheckedCastDirectValue.js";
import type { CrossTarget } from "./out/typescript/UncheckedCastCrossModule.js";

const localTarget: UncheckedCastTarget = UncheckedCastProbe.castLocal("hello");
const returnTarget: UncheckedCastTarget = UncheckedCastProbe.castReturn("hello");
const singleEvalTarget: UncheckedCastTarget = UncheckedCastProbe.castSingleEval();
const crossArg: string = UncheckedCastProbe.castCrossModuleArgument("cross");
const assignedTarget: UncheckedCastTarget = UncheckedCastProbe.castAssignment("assign");
const collection: {
  readonly items: Array<UncheckedCastTarget>;
  readonly item: UncheckedCastTarget;
} = UncheckedCastProbe.castArrayAndRecord("coll");
const switched: UncheckedCastTarget = UncheckedCastProbe.castSwitchValue(1, "sw");
const memberLabel: string = UncheckedCastProbe.castMemberRead({ label: "ok" });
const nullableLabel: string = UncheckedCastProbe.castNullableMemberRead({ label: "ok" });
const boundGreet: () => string = UncheckedCastProbe.castBoundMethod({
  label: "ok",
  greet: () => "hi"
});
const child: ChildTarget = new ChildTarget("c", 1);
const downcast: ChildTarget = UncheckedCastProbe.castDowncast(child);
const upcast: ParentTarget = UncheckedCastProbe.keepAssignableUpcast(child);
const numeric: number = UncheckedCastProbe.keepAssignableNumeric(7);
const fromDyn: UncheckedCastTarget = UncheckedCastProbe.keepDynamicSource("dyn");
const primitive: number = UncheckedCastProbe.castUnrelatedPrimitive("42");
const modeValue: "fast" | "safe" = UncheckedCastProbe.castModeFromInt(7);
const modesLocal: ("fast" | "safe")[] = UncheckedCastProbe.castModesLocal(["fast"]);
const modesReturn: ("fast" | "safe")[] = UncheckedCastProbe.castModesReturn(["safe"]);
const fromModeSources: {
  readonly fromCall: UncheckedCastTarget;
  readonly fromField: UncheckedCastTarget;
} = UncheckedCastProbe.castFromModeSource();
const directMode: "fast" | "safe" = UncheckedCastProbe.castDirectModeLocalAndReassign("fast", "safe");
const genericTagged: number = UncheckedCastProbe.castGenericTaggedArg("tagged");
const tsOptLit: { item?: UncheckedCastTarget | undefined } =
  UncheckedCastProbe.castTsOptionalRecordLiteral("opt-lit");
const tsOptAssigned: { item?: UncheckedCastTarget | undefined } =
  UncheckedCastProbe.castTsOptionalFieldAssign({}, "opt-set");
const undefOptArgs: {
  readonly target: UncheckedCastTarget | undefined;
  readonly mode: ("fast" | "safe") | undefined;
} = UncheckedCastProbe.castUndefinableOptionalArgs("u-target", "fast");
const fromDict: UncheckedCastTarget = UncheckedCastProbe.castDynamicAccessToTarget({ a: "1" });
const toDict: { [key: string]: number } = UncheckedCastProbe.castTargetToDynamicInt(localTarget);
const fromEither: UncheckedCastTarget = UncheckedCastProbe.castEitherToTarget("x");
const toEither: string | number = UncheckedCastProbe.castTargetToEither(localTarget);
const parentHandler: ContravariantHandler<ParentTarget> = UncheckedCastProbe.castHandlerToParent(
  new ContravariantHandler<ChildTarget>(() => {})
);
const nullableHandler: ContravariantHandler<string | null> =
  UncheckedCastProbe.castHandlerToNullable(new ContravariantHandler<string>(() => {}));
const richCount: number = UncheckedCastProbe.castRichSenderCall(new BaseSender());
const holderAfter: ParentTarget = UncheckedCastProbe.castWritableFieldAssign(
  new MutableHolder(child),
  child
);
const optionalFn: (arg0: ChildTarget, arg1?: number) => void =
  UncheckedCastProbe.castRequiredToOptionalFn((_p: ParentTarget, _n: number) => {});
const looped: number[] = UncheckedCastProbe.castStatementLoop([1, 2]);
const fastCode: number = UncheckedCastProbe.fastCodeAtString("abc", 1);
const unsafeCode: number = UncheckedCastProbe.unsafeCodeAtString("abc", 1);
const fastCodeNarrowed: number = UncheckedCastProbe.fastCodeAtNarrowedNullString("abc", 0);
const fastCodeAlias: number = UncheckedCastProbe.fastCodeAtAliasString("abc", 2);
const widenedNullUnknownReturn: unknown = UncheckedCastProbe.widenNullableUnknownReturn(null);
const widenedNullUnknownArg: unknown = UncheckedCastProbe.widenNullableUnknownArg("ok");
const genericUnknown: unknown = UncheckedCastProbe.genericIdentityUnknown("reply");
const direct: CrossTarget = directCastToCrossTarget("direct");
const directVal: CrossTarget = directCastVal;
const directOnlyVal: CrossTarget = directOnlyCastVal;
const directOnlyList: CrossTarget[] = directOnlyCastList;

void [
  localTarget,
  returnTarget,
  singleEvalTarget,
  crossArg,
  assignedTarget,
  collection,
  switched,
  memberLabel,
  nullableLabel,
  boundGreet,
  downcast,
  upcast,
  numeric,
  fromDyn,
  primitive,
  modeValue,
  modesLocal,
  modesReturn,
  fromModeSources,
  directMode,
  genericTagged,
  tsOptLit,
  tsOptAssigned,
  undefOptArgs,
  fromDict,
  toDict,
  fromEither,
  toEither,
  parentHandler,
  nullableHandler,
  richCount,
  holderAfter,
  optionalFn,
  looped,
  fastCode,
  unsafeCode,
  fastCodeNarrowed,
  fastCodeAlias,
  widenedNullUnknownReturn,
  widenedNullUnknownArg,
  genericUnknown,
  direct,
  directVal,
  directOnlyVal,
  directOnlyList
];

import { PromiseResolveProbe } from "./out/typescript/PromiseResolveProbe.js";
import type { Reply, ReplyWithNote } from "./out/typescript/PromiseResolveProbe.js";
import type {
  HostReply,
  HostShellReply,
  HostShellReplyAlias,
  ModeReply,
  ModeSlot,
  NativeRenamedReply,
  TsOptReply
} from "./out/typescript/PromiseResolveCrossModule.js";

const reply: Reply = { status: 200 };
const nonNullPromise: Promise<Reply> = PromiseResolveProbe.completed(reply);
const inlinePromise: Promise<{ readonly status: number }> = PromiseResolveProbe.completedInline(reply);
const literalPromise: Promise<Reply> = PromiseResolveProbe.completedLiteral();
const optionalLiteralPromise: Promise<ReplyWithNote> = PromiseResolveProbe.completedOptionalLiteral();
const aliasPromise: Promise<Reply> = PromiseResolveProbe.completedAlias(reply);
const arrayPromise: Promise<Array<{ readonly status: number }>> = PromiseResolveProbe.completedArray([reply]);
const narrowedPromise: Promise<Reply> = PromiseResolveProbe.completedNarrowed(reply);
const dynamicPromise: Promise<Reply> = PromiseResolveProbe.completedDynamic(reply);
const nullablePromise: Promise<Reply | null> = PromiseResolveProbe.completedNullable(null);
const explicitNullPromise: Promise<Reply | null> = PromiseResolveProbe.completedExplicitNull();
const customThenable: PromiseLike<Reply> = {
  then<TResult1 = Reply, TResult2 = never>(
    onFulfilled?: ((value: Reply) => TResult1 | PromiseLike<TResult1>) | null | undefined,
    onRejected?: ((reason: unknown) => TResult2 | PromiseLike<TResult2>) | null | undefined
  ): PromiseLike<TResult1 | TResult2> {
    return Promise.resolve(reply).then(onFulfilled, onRejected);
  }
};
const thenablePromise: Promise<Reply> = PromiseResolveProbe.completedThenable(customThenable);
const chainedPromise: Promise<Reply> = PromiseResolveProbe.completedPromise(Promise.resolve(reply));
const crossSubtypePromise: Promise<number> = PromiseResolveProbe.completedCrossModuleSubtype();
const crossUnnarrowedPromise: Promise<number> = PromiseResolveProbe.completedCrossModuleUnnarrowed({
  code: 203,
  extra: false
});
const hostReplyPromise: Promise<HostReply> = PromiseResolveProbe.completedHostReply({ status: "ok" });
const tsOptFromPlainPromise: Promise<TsOptReply> = PromiseResolveProbe.completedTsOptFromPlain({
  status: 204
});
const tsOptLiteralNullPromise: Promise<TsOptReply> =
  PromiseResolveProbe.completedTsOptLiteralNullable(null);
const nativeRenamedPromise: Promise<NativeRenamedReply> =
  PromiseResolveProbe.completedNativeRenamedLiteral();
const chainedEnumLiteralPromise: Promise<ModeReply> =
  PromiseResolveProbe.completedChainedEnumLiteral();
const chainedDirectModePromise: Promise<"fast" | "safe"> =
  PromiseResolveProbe.completedChainedDirectMode();
const modeArrayPromise: Promise<Array<"fast" | "safe">> =
  PromiseResolveProbe.completedModeArray(["fast"]);
const hostShellAliasPromise: Promise<HostShellReplyAlias> =
  PromiseResolveProbe.completedHostShellAlias({ status: "ok" });
const hostShellValue: HostShellReply = { status: "ok" };
const hostShellIdentityPromise: Promise<HostShellReplyAlias> =
  PromiseResolveProbe.completedHostShellIdentity(hostShellValue);
const modeSlotPromise: Promise<ModeSlot> =
  PromiseResolveProbe.completedModeSlotFromStringSlot({
    mode: "fast",
    ok: true
  });
const unknownBoundaryPromise: Promise<unknown> =
  PromiseResolveProbe.completedUnknownFromBoundary(reply);
const unknownLocalPromise: Promise<unknown> =
  PromiseResolveProbe.completedUnknownFromBoundaryLocal("ok");
const unknownNullablePromise: Promise<unknown> =
  PromiseResolveProbe.completedUnknownFromBoundaryNullable(null);
const unknownLiteralPromise: Promise<unknown> =
  PromiseResolveProbe.completedUnknownFromBoundaryLiteral();
const unknownExistingPromise: Promise<unknown> =
  PromiseResolveProbe.completedUnknownFromBoundaryExistingPromise(Promise.resolve(reply));
const alreadyUnknownPromise: Promise<unknown> =
  PromiseResolveProbe.completedAlreadyUnknown(reply);
const unknownGenericPairPromise: Promise<unknown> =
  PromiseResolveProbe.completedUnknownGenericPair();
const unknownGenericParamPromise: Promise<unknown> =
  PromiseResolveProbe.completedUnknownGenericParam(reply);
const unknownDynamicPromise: Promise<unknown> =
  PromiseResolveProbe.completedUnknownFromBoundaryDynamic(reply);
const identicalWidgetPromise: Promise<{ readonly kind: "widget"; readonly id: string }> =
  PromiseResolveProbe.completedIdenticalTsTypeCast({ kind: "widget", id: "w1" });

// @ts-expect-error Nullable Promise.resolve result must not satisfy non-null Promise<Reply>.
const wrongNullable: Promise<Reply> = PromiseResolveProbe.completedNullable(null);
// @ts-expect-error Explicit null Promise.resolve result must not satisfy non-null Promise<Reply>.
const wrongExplicitNull: Promise<Reply> = PromiseResolveProbe.completedExplicitNull();

void [
  nonNullPromise,
  inlinePromise,
  literalPromise,
  optionalLiteralPromise,
  aliasPromise,
  arrayPromise,
  narrowedPromise,
  dynamicPromise,
  nullablePromise,
  explicitNullPromise,
  thenablePromise,
  chainedPromise,
  crossSubtypePromise,
  crossUnnarrowedPromise,
  hostReplyPromise,
  tsOptFromPlainPromise,
  tsOptLiteralNullPromise,
  nativeRenamedPromise,
  chainedEnumLiteralPromise,
  chainedDirectModePromise,
  modeArrayPromise,
  hostShellAliasPromise,
  hostShellIdentityPromise,
  modeSlotPromise,
  unknownBoundaryPromise,
  unknownLocalPromise,
  unknownNullablePromise,
  unknownLiteralPromise,
  unknownExistingPromise,
  alreadyUnknownPromise,
  unknownGenericPairPromise,
  unknownGenericParamPromise,
  unknownDynamicPromise,
  identicalWidgetPromise,
  wrongNullable,
  wrongExplicitNull
];

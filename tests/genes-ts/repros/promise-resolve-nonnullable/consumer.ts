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
  wrongNullable,
  wrongExplicitNull
];

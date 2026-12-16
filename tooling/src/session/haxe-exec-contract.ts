/** Maximum UTF-8 bytes accepted across Haxe environment names and values. */
export const HAXE_ENVIRONMENT_TEXT_LIMIT = 64 * 1_024;

/** Maximum serialized environment bytes the raw-exec helper will retain. */
export const HAXE_ENVIRONMENT_PAYLOAD_LIMIT = 128 * 1_024;

/**
 * First helper argument when the host passes a lifeline. The lifeline is
 * one end of a socket pair at `HAXE_HOST_LIFELINE_FD`; only the host holds
 * the other end. See `haxe-exec-watchdog.ts`.
 */
export const HAXE_HOST_LIFELINE_ARGUMENT = "--host-lifeline";

/** Descriptor of the lifeline in the raw-exec helper. */
export const HAXE_HOST_LIFELINE_FD = 3;

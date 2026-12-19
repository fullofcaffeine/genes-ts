import type {
  ArtifactFailureFact,
  ArtifactFailureKind,
} from "./types.js";

export class ArtifactTransactionError extends Error {
  readonly failure: ArtifactFailureFact;

  constructor(kind: ArtifactFailureKind, subject: string) {
    super(`${kind}: ${subject}`);
    this.name = "ArtifactTransactionError";
    this.failure = { kind, subject };
  }
}

/**
 * The publication is committed and its new files are final, but the private
 * clean-up after it failed. `failure` and `cause` say why. The next
 * `recoverArtifacts` call finishes the clean-up, also in the same process.
 */
export class CommittedPublicationError extends ArtifactTransactionError {
  override readonly cause: unknown;

  constructor(cause: unknown, transactionRoot: string) {
    const { kind, subject } =
      cause instanceof ArtifactTransactionError
        ? cause.failure
        : { kind: "filesystem-unsupported" as const, subject: transactionRoot };
    super(kind, subject);
    this.name = "CommittedPublicationError";
    this.cause = cause;
  }
}

export function artifactFailure(
  kind: ArtifactFailureKind,
  subject: string,
): never {
  throw new ArtifactTransactionError(kind, subject);
}

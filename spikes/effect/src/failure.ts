// Failures map one-to-one onto the contract's error codes and exit codes (docs/cli-contract.md).
import { Effect, Schema } from "effect"

export const CODES = [
  "internal",
  "usage",
  "not_found",
  "denied",
  "lease_held",
  "refused",
  "invalid",
  "integrity"
] as const
export type Code = (typeof CODES)[number]

export const EXIT: Record<Code, number> = {
  internal: 1,
  usage: 2,
  not_found: 3,
  denied: 4,
  lease_held: 5,
  refused: 6,
  invalid: 7,
  integrity: 8
}

export class CosFailure extends Schema.TaggedError<CosFailure>()("CosFailure", {
  code: Schema.Literals(CODES),
  message: Schema.String
}) {}

/** A model provider failed a call. Becomes a station.failed event, not a CLI failure. */
export class ModelError extends Schema.TaggedError<ModelError>()("ModelError", {
  message: Schema.String
}) {}

export const cosFail = (code: Code, message: string) => Effect.fail(new CosFailure({ code, message }))

export const failure = (code: Code, message: string) => new CosFailure({ code, message })

export const messageOf = (e: unknown): string =>
  e instanceof Error ? e.message : typeof e === "object" && e !== null && "message" in e ? String(e.message) : String(e)

/** True for a CosFailure, however it was constructed. */
export const isCosFailureValue = (e: unknown): e is CosFailure =>
  typeof e === "object" && e !== null && (e as { _tag?: unknown })._tag === "CosFailure"

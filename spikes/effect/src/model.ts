// The model port (ADR-0002 decision 8). Only the offline `fake` provider exists in this spike.
import { Context, Effect, Layer } from "effect"
import { ModelError } from "./failure.ts"
import type { Settings } from "./env.ts"

export interface Completion {
  readonly text: string
  readonly spend_usd: number
}

export class ModelProvider extends Context.Service<ModelProvider, {
  readonly complete: (prompt: string) => Effect.Effect<Completion, ModelError>
}>()("cos/ModelProvider") {
  static readonly layer = (settings: Settings) =>
    Layer.succeed(ModelProvider, ModelProvider.of({
      complete: (prompt) => {
        if (settings.provider !== "fake") {
          return Effect.fail(new ModelError({ message: `unsupported COS_MODEL_PROVIDER: ${settings.provider}` }))
        }
        return Effect.gen(function*() {
          if (settings.fakeDelayMs > 0) yield* Effect.sleep(settings.fakeDelayMs)
          if (settings.fakeFail) return yield* Effect.fail(new ModelError({ message: "COS_FAKE_FAIL=1" }))
          return { text: `[fake] ${prompt}`, spend_usd: 0 }
        })
      }
    }))
}

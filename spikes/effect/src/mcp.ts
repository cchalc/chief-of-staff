// `cos mcp`: an MCP server on stdio over the same operations as the CLI. Six tools, none of which
// answers a gate, lifts a kill or relaxes a mode (contract: cos mcp).
import { BunServices } from "@effect/platform-bun"
import { Context, Effect, Layer, Schema } from "effect"
import { McpProtocol, McpServer, Tool, Toolkit } from "effect/ai"
import type { Settings } from "./env.ts"
import type { CosFailure } from "./failure.ts"
import { loadPacks, type PackSet } from "./packs.ts"
import { domainsOp, eventsOp, gateListOp, intakeOp, setControlOp, statusOp } from "./ops.ts"
import { Store } from "./store.ts"

const ToolError = Schema.Struct({ code: Schema.String, message: Schema.String })
const toToolError = (e: CosFailure) => ({ code: e.code, message: e.message })

const Tools = Toolkit.make(
  Tool.make("cos_domains", {
    description: "List the loaded domain packs.",
    parameters: Tool.EmptyParams,
    success: Schema.Unknown,
    failure: ToolError,
    failureMode: "return"
  }),
  Tool.make("cos_intake", {
    description: "Create an item in a domain. The payload must match the pack's intake schema.",
    parameters: Schema.Struct({ domain: Schema.String, payload: Schema.Unknown }),
    success: Schema.Unknown,
    failure: ToolError,
    failureMode: "return"
  }),
  Tool.make("cos_status", {
    description: "Status of one item, or of all items when item_id is omitted.",
    parameters: Schema.Struct({ item_id: Schema.optional(Schema.String) }),
    success: Schema.Unknown,
    failure: ToolError,
    failureMode: "return"
  }),
  Tool.make("cos_events", {
    description: "The event log of one item.",
    parameters: Schema.Struct({ item_id: Schema.String }),
    success: Schema.Unknown,
    failure: ToolError,
    failureMode: "return"
  }),
  Tool.make("cos_gate_list", {
    description: "Open gates, with what they show and who may approve.",
    parameters: Schema.Struct({ domain: Schema.optional(Schema.String) }),
    success: Schema.Unknown,
    failure: ToolError,
    failureMode: "return"
  }),
  Tool.make("cos_kill_on", {
    description: "Set a kill. Stopping is allowed for agents; lifting a kill is not.",
    parameters: Schema.Struct({ scope: Schema.optional(Schema.String) }),
    success: Schema.Unknown,
    failure: ToolError,
    failureMode: "return"
  })
)

// Handlers run the shared operations with the store and settings captured from the outer layers.
const handlers = (packs: PackSet, settings: Settings, ctx: Context.Context<Store>) => {
  const run = <A>(effect: Effect.Effect<A, CosFailure, Store>) =>
    effect.pipe(Effect.provideContext(ctx), Effect.mapError(toToolError))
  return Tools.toLayer({
    cos_domains: () => run(domainsOp(packs)),
    cos_intake: ({ domain, payload }) => run(intakeOp(packs, domain, payload, "agent:mcp")),
    cos_status: ({ item_id }) => run(statusOp(packs, item_id)),
    cos_events: ({ item_id }) => run(eventsOp(packs, item_id)),
    cos_gate_list: ({ domain }) => run(gateListOp(packs, domain)),
    cos_kill_on: ({ scope }) => run(setControlOp(packs, { ...settings, agent: true }, "kill", "on", scope, "agent:mcp"))
  })
}

export const runMcp = (settings: Settings) =>
  Effect.gen(function*() {
    const packs = yield* loadPacks(settings.domainPaths)
    const ctx = yield* Effect.context<Store>()
    const server = McpServer.layerStdio({
      name: "cos",
      version: "1.0.0",
      protocols: [McpProtocol.v2025_06_18],
      registrations: McpServer.toolkit(Tools).pipe(Layer.provide(handlers(packs, settings, ctx))),
      onStdinEnd: "interrupt"
    })
    yield* Layer.launch(server.pipe(Layer.provide(BunServices.layer)))
  })

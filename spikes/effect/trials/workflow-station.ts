// Time-boxed trial of effect/workflow (unstable) for one station run. Not part of the cos binary.
// Question: does an execution keyed by item and station run its handler once when repeated?
import { Effect, Schema } from "effect"
import { Workflow, WorkflowEngine } from "effect/workflow"

const StationRun = Workflow.make("station_run", {
  payload: { item_id: Schema.String, station: Schema.String },
  success: Schema.String,
  idempotencyKey: (p) => `${p.item_id}:${p.station}`
})

let handlerCalls = 0

const handler = StationRun.toLayer(
  Effect.fn(function*(payload) {
    handlerCalls++
    return `ran ${payload.station} for ${payload.item_id}`
  })
)

const program = Effect.gen(function*() {
  const first = yield* StationRun.execute({ item_id: "item-1", station: "draft" })
  const second = yield* StationRun.execute({ item_id: "item-1", station: "draft" })
  return { first, second, handlerCalls }
}).pipe(Effect.provide(handler), Effect.provide(WorkflowEngine.layerMemory))

const result = await Effect.runPromise(program)
console.log(JSON.stringify(result))

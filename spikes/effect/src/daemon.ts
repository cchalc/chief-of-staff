// `cos daemon`: REST on 127.0.0.1 (HttpApi on Bun), ticks on each pack's cron schedules, and an
// optional interval tick (COS_TICK_INTERVAL_MS). REST never answers a gate or changes a control.
import { BunHttpServer } from "@effect/platform-bun"
import { Clock, Cron, Effect, Layer, Schema } from "effect"
import { HttpRouter } from "effect/http"
import { HttpApi, HttpApiBuilder, HttpApiEndpoint, HttpApiGroup, HttpApiSchema } from "effect/http-api"
import type { Settings } from "./env.ts"
import { type CosFailure, messageOf } from "./failure.ts"
import { loadPacks, type PackSet } from "./packs.ts"
import { eventsOp, gateListOp, intakeOp, statusOp } from "./ops.ts"
import { runTick } from "./tick.ts"

// Errors keep the contract's shape, {"error": {"code", "message"}}, with the HTTP status per code.
const ErrorBody = Schema.Struct({ code: Schema.String, message: Schema.String })

export class NotFoundError extends Schema.TaggedError<NotFoundError>()("NotFound", {
  error: ErrorBody
}, { httpApiStatus: 404 }) {}

export class InvalidError extends Schema.TaggedError<InvalidError>()("Invalid", {
  error: ErrorBody
}, { httpApiStatus: 422 }) {}

export class ServerError extends Schema.TaggedError<ServerError>()("ServerError", {
  error: ErrorBody
}, { httpApiStatus: 500 }) {}

const errors = [NotFoundError, InvalidError, ServerError]

const toApiError = (e: CosFailure) => {
  const error = { code: e.code, message: e.message }
  if (e.code === "not_found") return new NotFoundError({ error })
  if (e.code === "invalid" || e.code === "usage") return new InvalidError({ error })
  return new ServerError({ error })
}

const Json = Schema.Unknown

export const CosApi = HttpApi.make("cos")
  .add(
    HttpApiGroup.make("system").add(HttpApiEndpoint.get("health", "/v1/health", { success: Json }))
  )
  .add(
    HttpApiGroup.make("items")
      .add(HttpApiEndpoint.get("list", "/v1/items", { success: Json, error: errors }))
      .add(HttpApiEndpoint.get("status", "/v1/items/:id", {
        params: { id: Schema.String },
        success: Json,
        error: errors
      }))
      .add(HttpApiEndpoint.get("events", "/v1/items/:id/events", {
        params: { id: Schema.String },
        success: Json,
        error: errors
      }))
      .add(HttpApiEndpoint.post("intake", "/v1/items", {
        payload: Schema.Struct({ domain: Schema.String, payload: Json }),
        success: Json.pipe(HttpApiSchema.status(201)),
        error: errors
      }))
  )
  .add(
    HttpApiGroup.make("gates").add(HttpApiEndpoint.get("list", "/v1/gates", { success: Json, error: errors }))
  )

const mapped = <A, R>(effect: Effect.Effect<A, CosFailure, R>) => effect.pipe(Effect.mapError(toApiError))

// Each group is built over the loaded packs. Handlers call the same operations as the CLI.
const systemGroup = HttpApiBuilder.group(CosApi, "system", (handlers) =>
  Effect.succeed(handlers.handle("health", () => Effect.succeed({ ok: true }))))

const itemsGroup = (packs: PackSet) =>
  HttpApiBuilder.group(CosApi, "items", (handlers) =>
    Effect.succeed(
      handlers
        .handle("list", () => mapped(statusOp(packs)))
        .handle("status", ({ params }) => mapped(statusOp(packs, params.id)))
        .handle("events", ({ params }) => mapped(eventsOp(packs, params.id)))
        .handle("intake", ({ payload }) => mapped(intakeOp(packs, payload.domain, payload.payload, "human:cli")))
    ))

const gatesGroup = (packs: PackSet) =>
  HttpApiBuilder.group(CosApi, "gates", (handlers) =>
    Effect.succeed(handlers.handle("list", () => mapped(gateListOp(packs)))))

/** Runs one tick and reports a failure on stderr. The daemon keeps going. */
const tickQuietly = (packs: PackSet, domain: string | undefined, reason: string) =>
  runTick(packs, domain).pipe(
    Effect.catch((e) =>
      Effect.sync(() => {
        process.stderr.write(`${JSON.stringify({ daemon: "tick", reason, domain: domain ?? null, error: messageOf(e) })}\n`)
      })
    ),
    Effect.asVoid
  )

/** Sleeps to each fire time of a five-field cron expression, then ticks the domain. */
const cronLoop = (packs: PackSet, domain: string, expr: string) =>
  Effect.gen(function*() {
    const cron = Cron.parseUnsafe(expr)
    for (;;) {
      const now = yield* Clock.currentTimeMillis
      const next = Cron.sequence(cron, new Date(now)).next().value
      if (next === undefined) return
      yield* Effect.sleep(Math.max(0, next.getTime() - now))
      yield* tickQuietly(packs, domain, "schedule")
    }
  })

export const runDaemon = (settings: Settings) =>
  Effect.gen(function*() {
    const packs = yield* loadPacks(settings.domainPaths)
    const routes = HttpApiBuilder.layer(CosApi).pipe(
      Layer.provide([systemGroup, itemsGroup(packs), gatesGroup(packs)])
    )
    const server = HttpRouter.serve(routes, { disableListenLog: true }).pipe(
      Layer.provide(BunHttpServer.layer({ port: settings.port, hostname: "127.0.0.1" }))
    )
    yield* Effect.scoped(Effect.gen(function*() {
      yield* Layer.build(server)
      process.stdout.write(`${JSON.stringify({ ready: true, port: settings.port })}\n`)
      for (const pack of packs.values()) {
        for (const expr of pack.cron) {
          yield* Effect.forkScoped(cronLoop(packs, pack.name, expr))
        }
      }
      if (settings.tickIntervalMs !== null) {
        const interval = Math.max(1, settings.tickIntervalMs)
        yield* Effect.forkScoped(
          tickQuietly(packs, undefined, "interval").pipe(Effect.andThen(Effect.sleep(interval)), Effect.forever)
        )
      }
      return yield* Effect.never
    }))
  })

// The tick: one pass over every non-terminal item in scope (ADR-0002, docs/cli-contract.md#commands).
// Order matters and is fail-closed: controls are read and checked first (a deny changes nothing),
// then the lease is taken, then each item is advanced by the pure `decide` with effects at the edge.
import { Clock, Effect, Ref } from "effect"
import { randomUUID } from "node:crypto"
import {
  controlProblems,
  decide,
  effectiveMode,
  fold,
  killedAt,
  renderPrompt,
  stationOf,
  type Action,
  type ControlRow,
  type EventDraft,
  type ItemView,
  type Pack,
  type Station
} from "./core.ts"
import { cosFail, messageOf } from "./failure.ts"
import { Env } from "./env.ts"
import { ModelProvider } from "./model.ts"
import { nowIso } from "./ops.ts"
import type { PackSet } from "./packs.ts"
import { Store } from "./store.ts"

export interface TickStep {
  readonly item_id: string
  readonly station: string
  readonly result: string
}

interface Outcome {
  readonly ok: boolean
  readonly output: unknown
  readonly spend: number
  readonly error: string
}

const runScript = (dir: string, argv: ReadonlyArray<string>, input: unknown) =>
  Effect.acquireUseRelease(
    Effect.sync(() =>
      Bun.spawn([...argv], {
        cwd: dir,
        stdin: new Blob([JSON.stringify(input)]),
        stdout: "pipe",
        stderr: "pipe"
      })
    ),
    (proc) =>
      Effect.tryPromise({
        try: async () => {
          const [out, err, code] = await Promise.all([
            new Response(proc.stdout).text(),
            new Response(proc.stderr).text(),
            proc.exited
          ])
          if (code !== 0) throw new Error(`script exited ${code}: ${err.trim()}`)
          return { output: out.trim(), spend: 0 }
        },
        catch: (e) => e
      }),
    (proc) => Effect.sync(() => proc.kill())
  )

/** Runs one station. Every failure, including a timeout, comes back as a value so it can be recorded. */
const runStation = (
  pack: Pack & { readonly dir: string },
  station: Station,
  view: ItemView,
  itemId: string,
  model: ModelProvider["Service"]
): Effect.Effect<Outcome> => {
  const body: Effect.Effect<{ output: unknown; spend: number }, unknown> =
    station.kind === "deterministic"
      ? Effect.succeed({ output: null, spend: 0 })
      : station.kind === "agent"
      ? Effect.gen(function*() {
        const prompt = yield* Effect.try({
          try: () => renderPrompt(station.prompt ?? "", view.payload, view.outputs),
          catch: messageOf
        })
        const c = yield* model.complete(prompt)
        return { output: c.text, spend: c.spend_usd }
      })
      : runScript(pack.dir, station.command ?? [], { item_id: itemId, domain: pack.name, payload: view.payload })
  return body.pipe(
    Effect.timeout(`${station.timeout_s} seconds`),
    Effect.map((v): Outcome => ({ ok: true, output: v.output, spend: v.spend, error: "" })),
    Effect.catch((e) => Effect.succeed<Outcome>({ ok: false, output: null, spend: 0, error: messageOf(e) }))
  )
}

export function runTick(packs: PackSet, domain: string | undefined) {
  return Effect.gen(function*() {
    const settings = yield* Env
    const store = yield* Store
    const model = yield* ModelProvider

    if (domain !== undefined && !packs.has(domain)) return yield* cosFail("not_found", `no domain "${domain}"`)

    // 1. Controls first. A malformed row or a global kill denies before anything is touched.
    const rows: ReadonlyArray<ControlRow> = yield* store.controls()
    const bad = controlProblems(rows)
    if (bad.length > 0) return yield* cosFail("denied", `controls cannot be read (${bad[0]})`)
    if (rows.some((r) => r.scope === "global" && r.key === "kill" && r.value === "on")) {
      return yield* cosFail("denied", "a global kill is on")
    }

    const scoped = [...packs.values()].filter((p) => domain === undefined || p.name === domain)
    const allShadow = scoped.length > 0 && scoped.every((p) => effectiveMode(p.mode, rows, p.name) === "shadow")

    // 2. The lease. Held by another tick: exit 5 and nothing happens.
    const tickId = randomUUID()
    const ttl = settings.leaseTtlMs
    const nowMs = Clock.currentTimeMillis
    const held = yield* store.acquireLease(tickId, yield* nowMs, ttl)
    if (!held) return yield* cosFail("lease_held", "another tick holds the lease")

    const steps: TickStep[] = []
    const lost = yield* Ref.make(false)

    const heartbeat = Effect.sleep(`${Math.max(1, Math.floor(ttl / 3))} millis`).pipe(
      Effect.andThen(Effect.gen(function*() {
        const ok = yield* store.renewLease(tickId, yield* nowMs, ttl)
        if (!ok) yield* Ref.set(lost, true)
      })),
      Effect.catch(() => Ref.set(lost, true)),
      Effect.forever
    )

    const work = Effect.gen(function*() {
      yield* Effect.forkScoped(heartbeat)
      const entries = (yield* store.items()).filter((i) => domain === undefined || i.domain === domain)
      for (const entry of entries) {
        const pack = packs.get(entry.domain)
        if (pack === undefined) continue
        if (yield* Ref.get(lost)) return yield* cosFail("lease_held", "the tick lease was lost")
        yield* processItem(pack, entry.item_id, rows, steps, () => Ref.get(lost))
      }
      if (!allShadow) {
        const at = yield* nowIso
        yield* store.appendEvent({
          stream: "ticks", item_id: null, domain: null, type: "tick.completed", station: null,
          attempt: null, payload: { tick_id: tickId, steps }, actor: "system", at
        })
      }
      return { tick_id: tickId, steps }
    })

    return yield* Effect.scoped(work).pipe(
      Effect.ensuring(store.releaseLease(tickId).pipe(Effect.ignore))
    )
  })
}

/** Advances one item until it waits, finishes, fails or is denied. A failed station is not retried
 * within the same tick; the next tick tries again, until the cap fails the item. */
function processItem(
  pack: Pack & { readonly dir: string },
  itemId: string,
  rows: ReadonlyArray<ControlRow>,
  steps: TickStep[],
  isLost: () => Effect.Effect<boolean>
) {
  return Effect.gen(function*() {
    const settings = yield* Env
    const store = yield* Store
    const model = yield* ModelProvider
    const events = yield* store.itemEvents(itemId)
    let view = fold(pack, events)
    if (view === undefined || view.state !== "ready") return

    const mode = effectiveMode(pack.mode, rows, pack.name, itemId)
    const at = () => nowIso
    const append = (
      type: string,
      station: string | null,
      attempt: number | null,
      payload: Record<string, unknown>,
      actor: string
    ) =>
      Effect.gen(function*() {
        yield* store.appendEvent({
          stream: `item:${itemId}`, item_id: itemId, domain: pack.name, type, station, attempt,
          payload, actor, at: yield* at()
        } satisfies EventDraft)
      })
    const refold = () =>
      Effect.gen(function*() {
        const latest = yield* store.itemEvents(itemId)
        return fold(pack, latest) as ItemView
      })

    const killed = killedAt(rows, pack.name, itemId)
    if (killed !== null) {
      if (mode !== "shadow") {
        yield* append("control.denied", view.station, null, { scope: killed }, "system")
      }
      steps.push({ item_id: itemId, station: view.station ?? "", result: "denied" })
      return
    }

    if (mode === "shadow") {
      if (decide(pack, view).tag !== "stop") {
        steps.push({ item_id: itemId, station: view.station ?? "", result: "planned" })
      }
      return
    }

    for (;;) {
      if (yield* isLost()) return yield* cosFail("lease_held", "the tick lease was lost")
      const action: Action = decide(pack, view)
      switch (action.tag) {
        case "stop":
          return
        case "invalid":
          return yield* cosFail("internal", action.reason)
        case "abandon": {
          yield* append("station.abandoned", action.station, action.attempt, { reason: "stale attempt" }, "system")
          steps.push({ item_id: itemId, station: action.station, result: "abandoned" })
          view = yield* refold()
          continue
        }
        case "fail":
          yield* append("item.failed", view.station, null, { reason: action.reason }, "system")
          steps.push({ item_id: itemId, station: view.station ?? "", result: "failed" })
          return
        case "finish": {
          yield* append(action.outcome === "done" ? "item.done" : "item.rejected", view.station, null, {}, "system")
          steps.push({ item_id: itemId, station: view.station ?? "", result: action.outcome })
          return
        }
        case "open_gate": {
          const gate = stationOf(pack, action.station)
          yield* append("gate.opened", action.station, null, { ask: gate?.ask ?? "" }, "system")
          steps.push({ item_id: itemId, station: action.station, result: "gate_opened" })
          return
        }
        case "run": {
          const st = action.station
          const attempt = action.attempt
          if (mode === "log" && st.kind === "script" && (st.external ?? true)) {
            yield* append("station.started", st.id, attempt, {}, "system")
            yield* append("station.completed", st.id, attempt, { skipped: "mode=log" }, "system")
            steps.push({ item_id: itemId, station: st.id, result: "completed" })
            view = yield* refold()
            continue
          }
          yield* append("station.started", st.id, attempt, {}, "system")
          const outcome = yield* runStation(pack, st, view, itemId, model)
          if (outcome.ok) {
            yield* append("station.completed", st.id, attempt, { output: outcome.output, spend_usd: outcome.spend }, "system")
            steps.push({ item_id: itemId, station: st.id, result: "completed" })
            view = yield* refold()
            continue
          }
          yield* append("station.failed", st.id, attempt, { error: outcome.error }, "system")
          steps.push({ item_id: itemId, station: st.id, result: "failed" })
          view = yield* refold()
          // The cap is checked straight after a failure, so the item is failed in the tick that exhausts it.
          const next = decide(pack, view)
          if (next.tag === "fail") {
            yield* append("item.failed", st.id, null, { reason: next.reason }, "system")
          }
          return
        }
      }
    }
  })
}

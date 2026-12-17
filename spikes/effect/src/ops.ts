// Operations shared by every shell (CLI, REST, MCP). Each maps onto a contract command and returns
// the JSON value the contract prints. Shells add no capability of their own (ADR-0002 decision 6).
import { Clock, Effect } from "effect"
import { randomUUID } from "node:crypto"
import {
  fold,
  hashEvent,
  isTerminal,
  nextOn,
  stationOf,
  STRICTNESS,
  strictest,
  MODES,
  type ControlRow,
  type EventDraft,
  type EventRow,
  type ItemView,
  type Mode
} from "./core.ts"
import { cosFail, failure, type CosFailure } from "./failure.ts"
import type { Settings } from "./env.ts"
import { Store } from "./store.ts"
import type { PackSet } from "./packs.ts"

export const nowIso: Effect.Effect<string> = Effect.map(Clock.currentTimeMillis, (ms) => new Date(ms).toISOString())

const HUMAN = /^human:[a-z][a-z0-9_.-]*$/
const AGENT = /^agent:[A-Za-z0-9_.-]+$/
const SCOPE = /^(global|domain:[a-z][a-z0-9_]*|item:[^\s]+)$/

/** The actor for a state-changing command: an agent when COS_AGENT is set, otherwise `--as`. */
export function actorFor(as: string | undefined, settings: Settings): string | CosFailure {
  if (settings.agent) return as !== undefined && AGENT.test(as) ? as : "agent:cli"
  if (as === undefined) return failure("usage", "--as <human> or --as agent:<name> is required")
  if (as.startsWith("agent:")) {
    return AGENT.test(as) ? as : failure("usage", `agent name "${as}" is not valid`)
  }
  const id = `human:${as}`
  return HUMAN.test(id) ? id : failure("usage", `human id "${as}" is not valid`)
}

const isAgent = (actor: string) => actor.startsWith("agent:")

const draft = (
  itemId: string,
  domain: string,
  type: string,
  station: string | null,
  attempt: number | null,
  payload: Record<string, unknown>,
  actor: string,
  at: string
): EventDraft => ({ stream: `item:${itemId}`, item_id: itemId, domain, type, station, attempt, payload, actor, at })

export interface ItemStatus {
  readonly item_id: string
  readonly domain: string
  readonly state: string
  readonly station: string | null
  readonly outputs: Record<string, unknown>
  readonly attempts: Record<string, number>
  readonly spend_usd: number
}

const statusOf = (v: ItemView): ItemStatus => ({
  item_id: v.item_id,
  domain: v.domain,
  state: v.state,
  station: v.station,
  outputs: v.outputs,
  attempts: v.attempts,
  spend_usd: v.spend_usd
})

/** Reads and folds one item. Its pack may be absent; the fold then cannot follow transitions. */
export const itemView = (packs: PackSet, itemId: string) =>
  Effect.gen(function*() {
    const store = yield* Store
    const rows = yield* store.itemEvents(itemId)
    if (rows.length === 0) return yield* cosFail("not_found", `no item "${itemId}"`)
    const domain = rows[0]?.domain ?? ""
    const view = fold(packs.get(domain), rows)
    if (view === undefined) return yield* cosFail("internal", `item "${itemId}" has no intake event`)
    return { rows, view }
  })

export const domainsOp = (packs: PackSet) =>
  Effect.succeed({
    domains: [...packs.values()].map((p) => ({ name: p.name, version: p.version, mode: p.mode, path: p.dir }))
  })

export const intakeOp = (packs: PackSet, domain: string, payload: unknown, actor: string) =>
  Effect.gen(function*() {
    const store = yield* Store
    const pack = packs.get(domain)
    if (!pack) return yield* cosFail("not_found", `no domain "${domain}"`)
    if (typeof payload !== "object" || payload === null || Array.isArray(payload)) {
      return yield* cosFail("invalid", "payload must be a JSON object")
    }
    const problem = pack.intakeError(payload)
    if (problem !== null) return yield* cosFail("invalid", problem)
    const id = randomUUID()
    const at = yield* nowIso
    yield* store.appendEvent(draft(id, domain, "item.received", null, null, payload as Record<string, unknown>, actor, at))
    return { item_id: id, domain, state: "ready", station: pack.flow.start }
  })

export const statusOp = (packs: PackSet, itemId?: string) =>
  Effect.gen(function*() {
    if (itemId !== undefined) {
      const { view } = yield* itemView(packs, itemId)
      return statusOf(view)
    }
    const store = yield* Store
    const out: ItemStatus[] = []
    for (const ref of [...(yield* store.items())].reverse()) {
      const { view } = yield* itemView(packs, ref.item_id)
      out.push(statusOf(view))
    }
    return { items: out }
  })

export const eventsOp = (packs: PackSet, itemId: string) =>
  Effect.gen(function*() {
    const { rows } = yield* itemView(packs, itemId)
    return { events: rows }
  })

export const gateListOp = (packs: PackSet, domain?: string) =>
  Effect.gen(function*() {
    const store = yield* Store
    const gates: unknown[] = []
    for (const ref of yield* store.items()) {
      if (domain !== undefined && ref.domain !== domain) continue
      const pack = packs.get(ref.domain)
      if (!pack) continue
      const { view } = yield* itemView(packs, ref.item_id)
      if (view.state !== "waiting_gate" || !view.gate_open || view.station === null) continue
      const gate = stationOf(pack, view.station)
      const shows: Record<string, unknown> = {}
      for (const s of gate?.shows ?? []) shows[s] = view.outputs[s] ?? null
      gates.push({
        item_id: view.item_id,
        domain: view.domain,
        station: view.station,
        ask: gate?.ask ?? "",
        shows,
        approvers: pack.approvers
      })
    }
    return { gates }
  })

/** Answers the open gate. Only a configured human may; agents and strangers are refused and recorded. */
export const gateAnswerOp = (
  packs: PackSet,
  settings: Settings,
  itemId: string,
  answer: "approved" | "rejected",
  as: string | undefined,
  note: string | undefined
) =>
  Effect.gen(function*() {
    const store = yield* Store
    const actor = actorFor(as, settings)
    if (typeof actor !== "string") return yield* Effect.fail(actor)
    const { view } = yield* itemView(packs, itemId)
    const pack = packs.get(view.domain)
    if (!pack) return yield* cosFail("not_found", `no loaded pack for domain "${view.domain}"`)
    if (!view.gate_open || view.station === null) {
      return yield* cosFail("not_found", `item "${itemId}" has no open gate`)
    }
    const at = yield* nowIso
    const station = view.station
    const approver = actor.startsWith("human:") ? actor.slice("human:".length) : ""
    if (isAgent(actor) || !pack.approvers.includes(approver)) {
      yield* store.appendEvent(draft(itemId, view.domain, "gate.refused", station, null, { answer, note: note ?? null }, actor, at))
      return yield* cosFail("refused", `${actor} may not answer the gate on "${itemId}"`)
    }
    yield* store.appendEvent(draft(itemId, view.domain, "gate.answered", station, null, { answer, note: note ?? null }, actor, at))
    const next = nextOn(pack, station, answer)
    let state = "ready"
    if (next !== undefined && isTerminal(next)) {
      yield* store.appendEvent(draft(itemId, view.domain, next === "done" ? "item.done" : "item.rejected", station, null, {}, "system", at))
      state = next
    }
    return { item_id: itemId, station, answer, state }
  })

/** Sets a kill or a mode at a scope. Stopping is free; starting needs a human (contract: Controls). */
export const setControlOp = (
  packs: PackSet | null,
  settings: Settings,
  key: "kill" | "mode",
  value: string,
  scope: string | undefined,
  as: string | undefined
) =>
  Effect.gen(function*() {
    const store = yield* Store
    const target = scope ?? "global"
    if (!SCOPE.test(target)) return yield* cosFail("usage", `scope "${target}" is not global, domain:<name> or item:<id>`)
    if (key === "kill" && !["on", "off"].includes(value)) return yield* cosFail("usage", "kill takes on or off")
    if (key === "mode" && !(MODES as ReadonlyArray<string>).includes(value)) {
      return yield* cosFail("usage", "mode takes shadow, log or enforce")
    }
    const actor = actorFor(as, settings)
    if (typeof actor !== "string") return yield* Effect.fail(actor)
    const rows: ReadonlyArray<ControlRow> = yield* store.controls()
    const at = yield* nowIso
    const domain = target.startsWith("domain:") ? target.slice("domain:".length) : null

    let refusal: string | null = null
    if (isAgent(actor)) {
      if (key === "kill" && value === "off") refusal = "an agent may not lift a kill"
      if (key === "mode") {
        const base: Mode = packs === null
          ? "shadow"
          : domain !== null ? (packs.get(domain)?.mode ?? "enforce") : "enforce"
        const existing = rows.find((r) => r.scope === target && r.key === "mode")
        const current = existing && (MODES as ReadonlyArray<string>).includes(existing.value)
          ? strictest(base, existing.value as Mode)
          : base
        if (STRICTNESS[value as Mode] < STRICTNESS[current]) refusal = "an agent may tighten a mode, not relax it"
      }
    }
    const payload = { scope: target, key, value }
    if (refusal !== null) {
      yield* store.appendEvent({
        stream: "controls", item_id: null, domain, type: "control.refused", station: null,
        attempt: null, payload, actor, at
      })
      return yield* cosFail("refused", refusal)
    }
    yield* store.setControl({ scope: target, key, value }, {
      stream: "controls", item_id: null, domain, type: "control.set", station: null,
      attempt: null, payload, actor, at
    })
    return payload
  })

const recompute = (row: EventRow): string =>
  hashEvent(
    row.prev_hash,
    {
      stream: row.stream,
      item_id: row.item_id,
      domain: row.domain,
      type: row.type,
      station: row.station,
      attempt: row.attempt,
      payload: row.payload,
      actor: row.actor,
      at: row.at
    },
    JSON.stringify(row.payload)
  )

export const verifyOp = () =>
  Effect.gen(function*() {
    const store = yield* Store
    const rows: ReadonlyArray<EventRow> = yield* store.allEvents()
    const last = new Map<string, string>()
    for (const row of rows) {
      const expectedPrev = last.get(row.stream) ?? null
      if (row.prev_hash !== expectedPrev) {
        return yield* cosFail("integrity", `event ${row.seq} in stream ${row.stream} does not link to its predecessor`)
      }
      if (recompute(row) !== row.hash) {
        return yield* cosFail("integrity", `event ${row.seq} in stream ${row.stream} does not verify`)
      }
      last.set(row.stream, row.hash)
    }
    return { ok: true, streams: last.size, events: rows.length }
  })

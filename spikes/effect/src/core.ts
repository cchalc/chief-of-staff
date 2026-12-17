// The pure core (ADR-0002 decision 1). No I/O: no clock, no database, no process, no filesystem.
// `fold`/`transition` rebuild an item from its events; `decide` picks the next action; `evaluateControls`
// and `effectiveMode` resolve kills and modes fail-closed. The hash function is a pure computation.
import { createHash } from "node:crypto"

export type Mode = "shadow" | "log" | "enforce"
export type Terminal = "done" | "rejected"
export type ItemState = "ready" | "waiting_gate" | "done" | "rejected" | "failed"
export type StationKind = "deterministic" | "script" | "agent" | "gate"

export interface Station {
  readonly id: string
  readonly kind: StationKind
  readonly action?: string
  readonly command?: ReadonlyArray<string>
  readonly external?: boolean
  readonly prompt?: string
  readonly ask?: string
  readonly shows?: ReadonlyArray<string>
  readonly timeout_s: number
}

export interface Transition {
  readonly from: string
  readonly on: "completed" | "approved" | "rejected"
  readonly to: string
}

export interface Pack {
  readonly name: string
  readonly version: number
  readonly description: string
  readonly mode: Mode
  readonly approvers: ReadonlyArray<string>
  readonly caps: { readonly max_attempts: number; readonly max_spend_usd: number }
  readonly stations: ReadonlyArray<Station>
  readonly flow: { readonly start: string; readonly transitions: ReadonlyArray<Transition> }
}

export const MODES: ReadonlyArray<Mode> = ["shadow", "log", "enforce"]
const TERMINALS: ReadonlyArray<string> = ["done", "rejected"]
export const isTerminal = (id: string): id is Terminal => TERMINALS.includes(id)

export const stationOf = (pack: Pack, id: string): Station | undefined =>
  pack.stations.find((s) => s.id === id)

export const nextOn = (pack: Pack, from: string, on: string): string | undefined =>
  pack.flow.transitions.find((t) => t.from === from && t.on === on)?.to

// ---------------------------------------------------------------- pack structure

const PLACEHOLDER = /\{\{([^}]*)\}\}/g
const PAYLOAD_REF = /^payload\.[A-Za-z_][A-Za-z0-9_]*$/
const OUTPUT_REF = /^outputs\.([a-z][a-z0-9_]*)$/

/** Every problem with a pack the runtime checks beyond the JSON Schema. Empty means valid. */
export function packProblems(pack: Pack, dirName: string): string[] {
  const problems: string[] = []
  const ids = pack.stations.map((s) => s.id)
  if (pack.name !== dirName) problems.push(`name "${pack.name}" does not equal directory "${dirName}"`)
  for (const id of new Set(ids)) {
    if (ids.filter((x) => x === id).length > 1) problems.push(`station id "${id}" is not unique`)
  }
  const declared = new Set(ids)
  if (!declared.has(pack.flow.start)) problems.push(`flow.start "${pack.flow.start}" is not a station`)
  for (const t of pack.flow.transitions) {
    if (!declared.has(t.from)) problems.push(`transition from undeclared station "${t.from}"`)
    if (!declared.has(t.to) && !isTerminal(t.to)) problems.push(`transition to undeclared station "${t.to}"`)
  }
  const edges = (from: string) => pack.flow.transitions.filter((t) => t.from === from)
  // Every station reachable from the start.
  const seen = new Set<string>()
  const walk = (id: string) => {
    if (seen.has(id) || !declared.has(id)) return
    seen.add(id)
    for (const t of edges(id)) walk(t.to)
  }
  walk(pack.flow.start)
  for (const id of declared) if (!seen.has(id)) problems.push(`station "${id}" is not reachable from the start`)
  // Acyclic.
  const state = new Map<string, "visiting" | "done">()
  const visit = (id: string): boolean => {
    if (state.get(id) === "visiting") return false
    if (state.get(id) === "done" || !declared.has(id)) return true
    state.set(id, "visiting")
    for (const t of edges(id)) if (!visit(t.to)) return false
    state.set(id, "done")
    return true
  }
  if (!visit(pack.flow.start)) problems.push("the flow has a cycle")
  // Gate and non-gate transition shapes.
  for (const s of pack.stations) {
    const out = edges(s.id).map((t) => t.on)
    if (s.kind === "gate") {
      const ok = out.length === 2 && out.includes("approved") && out.includes("rejected")
      if (!ok) problems.push(`gate "${s.id}" needs exactly an approved and a rejected transition`)
    } else {
      const ok = out.length === 1 && out[0] === "completed"
      if (!ok) problems.push(`station "${s.id}" needs exactly one completed transition`)
    }
  }
  // Gate shows: stations that precede the gate.
  for (const s of pack.stations.filter((x) => x.kind === "gate")) {
    const ancestors = new Set<string>()
    const up = (id: string) => {
      for (const t of pack.flow.transitions) {
        if (t.to === id && !ancestors.has(t.from)) {
          ancestors.add(t.from)
          up(t.from)
        }
      }
    }
    up(s.id)
    for (const shown of s.shows ?? []) {
      if (!declared.has(shown)) problems.push(`gate "${s.id}" shows undeclared station "${shown}"`)
      else if (!ancestors.has(shown)) problems.push(`gate "${s.id}" shows "${shown}", which does not precede it`)
    }
  }
  // Templates: only {{payload.<field>}} and {{outputs.<station>}}, naming declared stations.
  for (const s of pack.stations) {
    for (const m of (s.prompt ?? "").matchAll(PLACEHOLDER)) {
      const expr = (m[1] ?? "").trim()
      const out = OUTPUT_REF.exec(expr)
      if (PAYLOAD_REF.test(expr)) continue
      if (out && declared.has(out[1] ?? "")) continue
      problems.push(`station "${s.id}" has an unknown placeholder {{${expr}}}`)
    }
  }
  return problems
}

/** Substitutes {{payload.x}} and {{outputs.y}}. Throws on anything else (a pack error at run time). */
export function renderPrompt(
  template: string,
  payload: Record<string, unknown>,
  outputs: Record<string, unknown>
): string {
  return template.replace(PLACEHOLDER, (_, raw: string) => {
    const expr = raw.trim()
    if (PAYLOAD_REF.test(expr)) {
      const value = payload[expr.slice("payload.".length)]
      return value === undefined || value === null ? "" : String(value)
    }
    const out = OUTPUT_REF.exec(expr)
    if (out) {
      const value = outputs[out[1] ?? ""]
      return value === undefined || value === null ? "" : String(value)
    }
    throw new Error(`unknown placeholder {{${expr}}}`)
  })
}

// ---------------------------------------------------------------- hash chain

export interface EventRow {
  readonly seq: number
  readonly stream: string
  readonly item_id: string | null
  readonly domain: string | null
  readonly type: string
  readonly station: string | null
  readonly attempt: number | null
  readonly payload: Record<string, unknown>
  readonly actor: string
  readonly at: string
  readonly prev_hash: string | null
  readonly hash: string
}

export interface EventDraft {
  readonly stream: string
  readonly item_id: string | null
  readonly domain: string | null
  readonly type: string
  readonly station: string | null
  readonly attempt: number | null
  readonly payload: Record<string, unknown>
  readonly actor: string
  readonly at: string
}

/** The contract's hash: SHA-256 over prev_hash, stream, item_id, domain, type, station, attempt,
 * payload (as stored), actor, at; joined with newlines, NULL as the empty string. */
export function hashEvent(prevHash: string | null, draft: EventDraft, payloadText: string): string {
  const fields = [
    prevHash ?? "",
    draft.stream,
    draft.item_id ?? "",
    draft.domain ?? "",
    draft.type,
    draft.station ?? "",
    draft.attempt === null ? "" : String(draft.attempt),
    payloadText,
    draft.actor,
    draft.at
  ]
  return createHash("sha256").update(fields.join("\n")).digest("hex")
}

// ---------------------------------------------------------------- item fold

export interface ItemView {
  readonly item_id: string
  readonly domain: string
  readonly state: ItemState
  readonly station: string | null
  readonly payload: Record<string, unknown>
  readonly outputs: Record<string, unknown>
  readonly attempts: Record<string, number>
  readonly failures: Record<string, number>
  readonly spend_usd: number
  readonly open: { readonly station: string; readonly attempt: number } | null
  readonly gate_open: boolean
  /** A terminal outcome decided by a completed station or an answered gate, not yet recorded. */
  readonly pending: Terminal | null
}

/** Pure transition: the next view after one event of an item stream. */
export function transition(pack: Pack | undefined, view: ItemView | undefined, ev: EventRow): ItemView | undefined {
  if (ev.type === "item.received") {
    return {
      item_id: ev.item_id ?? "",
      domain: ev.domain ?? "",
      state: "ready",
      station: pack?.flow.start ?? null,
      payload: ev.payload,
      outputs: {},
      attempts: {},
      failures: {},
      spend_usd: 0,
      open: null,
      gate_open: false,
      pending: null
    }
  }
  if (!view) return undefined
  const st = ev.station ?? view.station ?? ""
  switch (ev.type) {
    case "station.started": {
      const attempt = ev.attempt ?? 1
      return { ...view, attempts: { ...view.attempts, [st]: attempt }, open: { station: st, attempt } }
    }
    case "station.completed": {
      const spend = Number(ev.payload["spend_usd"] ?? 0)
      const to = pack ? nextOn(pack, st, "completed") : undefined
      const terminal = to !== undefined && isTerminal(to) ? to : null
      return {
        ...view,
        outputs: { ...view.outputs, [st]: ev.payload["output"] ?? null },
        spend_usd: view.spend_usd + (Number.isFinite(spend) ? spend : 0),
        open: null,
        station: to !== undefined && !terminal ? to : view.station,
        pending: terminal
      }
    }
    case "station.failed":
    case "station.abandoned":
      return {
        ...view,
        failures: { ...view.failures, [st]: (view.failures[st] ?? 0) + 1 },
        open: null
      }
    case "gate.opened":
      return { ...view, state: "waiting_gate", station: st, gate_open: true }
    case "gate.answered": {
      const answer = String(ev.payload["answer"] ?? "")
      const to = pack ? nextOn(pack, st, answer) : undefined
      const terminal = to !== undefined && isTerminal(to) ? to : null
      return {
        ...view,
        state: "ready",
        gate_open: false,
        station: to !== undefined && !terminal ? to : view.station,
        pending: terminal
      }
    }
    case "item.done":
      return { ...view, state: "done", pending: null }
    case "item.rejected":
      return { ...view, state: "rejected", pending: null }
    case "item.failed":
      return { ...view, state: "failed", pending: null }
    default:
      return view
  }
}

export function fold(pack: Pack | undefined, events: ReadonlyArray<EventRow>): ItemView | undefined {
  let view: ItemView | undefined
  for (const ev of events) view = transition(pack, view, ev)
  return view
}

// ---------------------------------------------------------------- decide

export type Action =
  | { readonly tag: "stop" }
  | { readonly tag: "abandon"; readonly station: string; readonly attempt: number }
  | { readonly tag: "fail"; readonly reason: "attempts" | "spend" }
  | { readonly tag: "finish"; readonly outcome: Terminal }
  | { readonly tag: "open_gate"; readonly station: string }
  | { readonly tag: "run"; readonly station: Station; readonly attempt: number }
  | { readonly tag: "invalid"; readonly reason: string }

/** The next action for a non-terminal item. Stale attempts (an open start with no finish) are
 * abandoned first; caps fail the item; a gate waits for a human. */
export function decide(pack: Pack, v: ItemView): Action {
  if (v.state !== "ready") return { tag: "stop" }
  if (v.open) return { tag: "abandon", station: v.open.station, attempt: v.open.attempt }
  if (v.pending) return { tag: "finish", outcome: v.pending }
  if (v.spend_usd >= pack.caps.max_spend_usd) return { tag: "fail", reason: "spend" }
  if (v.station === null) return { tag: "invalid", reason: "item has no station" }
  const st = stationOf(pack, v.station)
  if (!st) return { tag: "invalid", reason: `station "${v.station}" is not declared` }
  if (st.kind === "gate") return { tag: "open_gate", station: st.id }
  if ((v.failures[st.id] ?? 0) >= pack.caps.max_attempts) return { tag: "fail", reason: "attempts" }
  return { tag: "run", station: st, attempt: (v.attempts[st.id] ?? 0) + 1 }
}

// ---------------------------------------------------------------- controls

export interface ControlRow {
  readonly scope: string
  readonly key: string
  readonly value: string
}

const SCOPE = /^(global|domain:[a-z][a-z0-9_]*|item:[^\s]+)$/

/** Returns a reason for a malformed row (which denies), or null. */
export function controlProblem(row: ControlRow): string | null {
  if (!SCOPE.test(row.scope)) return `scope "${row.scope}" is not valid`
  if (row.key === "kill") return ["on", "off"].includes(row.value) ? null : `kill value "${row.value}" is not on|off`
  if (row.key === "mode") {
    return (MODES as ReadonlyArray<string>).includes(row.value) ? null : `mode value "${row.value}" is unknown`
  }
  return `control key "${row.key}" is unknown`
}

export function controlProblems(rows: ReadonlyArray<ControlRow>): string[] {
  return rows.map(controlProblem).filter((p): p is string => p !== null)
}

/** Scopes that apply to an item: global, its domain, and the item itself. */
export function appliesTo(scope: string, domain: string, itemId?: string): boolean {
  return scope === "global" || scope === `domain:${domain}` || (itemId !== undefined && scope === `item:${itemId}`)
}

/** The scope of an active kill that applies, or null. Callers check malformed rows first. */
export function killedAt(rows: ReadonlyArray<ControlRow>, domain: string, itemId?: string): string | null {
  const hit = rows.find((r) => r.key === "kill" && r.value === "on" && appliesTo(r.scope, domain, itemId))
  return hit ? hit.scope : null
}

export const STRICTNESS: Record<Mode, number> = { shadow: 3, log: 2, enforce: 1 }

export const strictest = (a: Mode, b: Mode): Mode => (STRICTNESS[a] >= STRICTNESS[b] ? a : b)

/** The pack default, made stricter by every applicable mode control. Controls can only tighten. */
export function effectiveMode(base: Mode, rows: ReadonlyArray<ControlRow>, domain: string, itemId?: string): Mode {
  let mode = base
  for (const r of rows) {
    if (r.key === "mode" && appliesTo(r.scope, domain, itemId) && (MODES as ReadonlyArray<string>).includes(r.value)) {
      mode = strictest(mode, r.value as Mode)
    }
  }
  return mode
}

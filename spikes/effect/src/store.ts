// The event store (ADR-0002 decision 2) on Effect SQL over bun:sqlite. The DDL is the repo's
// schemas/store.sql, applied unchanged (split into statements, since the driver runs one at a time).
import { Context, Effect, Layer } from "effect"
import { SqlClient } from "effect/sql/SqlClient"
import { SqliteClient } from "@effect/sql-sqlite-bun"
import { mkdirSync } from "node:fs"
import { join } from "node:path"
import storeSql from "../../../schemas/store.sql" with { type: "text" }
import { hashEvent, type ControlRow, type EventDraft, type EventRow } from "./core.ts"
import { failure, messageOf, type CosFailure } from "./failure.ts"

export interface ItemRef {
  readonly item_id: string
  readonly domain: string
}

interface EventDbRow {
  seq: number
  stream: string
  item_id: string | null
  domain: string | null
  type: string
  station: string | null
  attempt: number | null
  payload: string
  actor: string
  at: string
  prev_hash: string | null
  hash: string
}

const toRow = (r: EventDbRow): EventRow => ({ ...r, payload: JSON.parse(r.payload) as Record<string, unknown> })

/** Splits the DDL into statements: strips `--` comments, then splits on `;`. */
export function splitSql(text: string): string[] {
  return text
    .split("\n")
    .map((line) => line.replace(/--.*$/, ""))
    .join("\n")
    .split(";")
    .map((s) => s.trim())
    .filter((s) => s.length > 0)
}

const storeError = (e: unknown): CosFailure => {
  const message = messageOf(e)
  if (/UNIQUE constraint failed/i.test(message)) return failure("refused", "the store refused a duplicate completion")
  return failure("internal", message)
}

export interface StoreApi {
  readonly appendEvent: (draft: EventDraft) => Effect.Effect<EventRow, CosFailure>
  readonly itemEvents: (itemId: string) => Effect.Effect<ReadonlyArray<EventRow>, CosFailure>
  readonly allEvents: () => Effect.Effect<ReadonlyArray<EventRow>, CosFailure>
  readonly items: () => Effect.Effect<ReadonlyArray<ItemRef>, CosFailure>
  readonly controls: () => Effect.Effect<ReadonlyArray<ControlRow>, CosFailure>
  /** Upserts a control row and appends control.set in one transaction. */
  readonly setControl: (row: ControlRow, draft: EventDraft) => Effect.Effect<void, CosFailure>
  readonly acquireLease: (holder: string, nowMs: number, ttlMs: number) => Effect.Effect<boolean, CosFailure>
  readonly renewLease: (holder: string, nowMs: number, ttlMs: number) => Effect.Effect<boolean, CosFailure>
  readonly releaseLease: (holder: string) => Effect.Effect<void, CosFailure>
}

export class Store extends Context.Service<Store, StoreApi>()("cos/Store") {
  static readonly layer = (home: string) =>
    Layer.unwrap(Effect.sync(() => {
      // The directory must exist before the database opens, so create it first.
      mkdirSync(home, { recursive: true })
      return Layer.effect(Store, makeStore).pipe(
        Layer.provide(SqliteClient.layer({ filename: join(home, "cos.db") }))
      )
    }))
}

const makeStore = Effect.gen(function*() {
    const sql = yield* SqlClient
    const rows = yield* sql<{ user_version: number }>`PRAGMA user_version`.pipe(Effect.mapError(storeError))
    const version = rows[0]?.user_version ?? 0
    if (version > 1) return yield* Effect.fail(failure("internal", `store version ${version} is newer than this runtime`))
    if (version === 0) {
      for (const statement of splitSql(storeSql)) {
        yield* sql.unsafe(statement).pipe(Effect.mapError(storeError))
      }
      yield* sql.unsafe("PRAGMA user_version = 1").pipe(Effect.mapError(storeError))
    }

    const insert = (draft: EventDraft) =>
      Effect.gen(function*() {
        const last = yield* sql<{ hash: string }>`SELECT hash FROM events WHERE stream = ${draft.stream} ORDER BY seq DESC LIMIT 1`
        const prev = last[0]?.hash ?? null
        const payloadText = JSON.stringify(draft.payload)
        const hash = hashEvent(prev, draft, payloadText)
        const inserted = yield* sql<{ seq: number }>`INSERT INTO events (stream, item_id, domain, type, station, attempt, payload, actor, at, prev_hash, hash)
          VALUES (${draft.stream}, ${draft.item_id}, ${draft.domain}, ${draft.type}, ${draft.station}, ${draft.attempt}, ${payloadText}, ${draft.actor}, ${draft.at}, ${prev}, ${hash})
          RETURNING seq`
        return {
          seq: inserted[0]?.seq ?? 0,
          stream: draft.stream,
          item_id: draft.item_id,
          domain: draft.domain,
          type: draft.type,
          station: draft.station,
          attempt: draft.attempt,
          payload: draft.payload,
          actor: draft.actor,
          at: draft.at,
          prev_hash: prev,
          hash
        } satisfies EventRow
      })

    const api: StoreApi = {
      appendEvent: (draft) => sql.withTransaction(insert(draft)).pipe(Effect.mapError(storeError)),

      itemEvents: (itemId) =>
        sql<EventDbRow>`SELECT * FROM events WHERE stream = ${"item:" + itemId} ORDER BY seq`.pipe(
          Effect.map((rows) => rows.map(toRow)),
          Effect.mapError(storeError)
        ),

      allEvents: () =>
        sql<EventDbRow>`SELECT * FROM events ORDER BY seq`.pipe(
          Effect.map((rows) => rows.map(toRow)),
          Effect.mapError(storeError)
        ),

      items: () =>
        sql<{ item_id: string; domain: string }>`SELECT item_id, domain FROM events WHERE type = 'item.received' ORDER BY seq`.pipe(
          Effect.mapError(storeError)
        ),

      controls: () =>
        sql<ControlRow>`SELECT scope, key, value FROM controls ORDER BY scope, key`.pipe(
          Effect.mapError(storeError)
        ),

      setControl: (row, draft) =>
        sql.withTransaction(Effect.gen(function*() {
          yield* insert(draft)
          yield* sql`INSERT INTO controls (scope, key, value, set_by, set_at) VALUES (${row.scope}, ${row.key}, ${row.value}, ${draft.actor}, ${draft.at})
            ON CONFLICT(scope, key) DO UPDATE SET value = excluded.value, set_by = excluded.set_by, set_at = excluded.set_at`
        })).pipe(Effect.asVoid, Effect.mapError(storeError)),

      acquireLease: (holder, nowMs, ttlMs) =>
        sql.withTransaction(Effect.gen(function*() {
          yield* sql`INSERT INTO leases (name, holder, expires_at) VALUES ('tick', ${holder}, ${nowMs + ttlMs})
            ON CONFLICT(name) DO UPDATE SET holder = excluded.holder, expires_at = excluded.expires_at
            WHERE leases.expires_at <= ${nowMs} OR leases.holder = ${holder}`
          const rows = yield* sql<{ holder: string }>`SELECT holder FROM leases WHERE name = 'tick'`
          return rows[0]?.holder === holder
        })).pipe(Effect.mapError(storeError)),

      renewLease: (holder, nowMs, ttlMs) =>
        sql<{ holder: string }>`UPDATE leases SET expires_at = ${nowMs + ttlMs} WHERE name = 'tick' AND holder = ${holder} RETURNING holder`.pipe(
          Effect.map((rows) => rows.length === 1),
          Effect.mapError(storeError)
        ),

      releaseLease: (holder) =>
        sql`DELETE FROM leases WHERE name = 'tick' AND holder = ${holder}`.pipe(
          Effect.asVoid,
          Effect.mapError(storeError)
        )
    }
    return api
  })


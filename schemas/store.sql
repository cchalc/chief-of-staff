-- Chief of Staff store, version 1. Every runtime applies this DDL unchanged to $COS_HOME/cos.db
-- (SQLite, WAL mode) on first use, then sets PRAGMA user_version = 1. A database with a higher
-- user_version than the runtime knows is refused (exit 1); see docs/cli-contract.md#storage.

PRAGMA journal_mode = WAL;

-- Append-only. Never UPDATE or DELETE a row. State is the fold of a stream's events.
CREATE TABLE IF NOT EXISTS events (
  seq       INTEGER PRIMARY KEY AUTOINCREMENT,
  stream    TEXT    NOT NULL,              -- 'item:<item_id>', 'controls' or 'ticks'
  item_id   TEXT,                          -- set for item streams, NULL otherwise
  domain    TEXT,                          -- set for item streams and domain-scoped controls
  type      TEXT    NOT NULL,              -- see schemas/event.schema.json
  station   TEXT,                          -- station id, when the event concerns one
  attempt   INTEGER,                       -- 1-based attempt number for station.* events
  payload   TEXT    NOT NULL DEFAULT '{}', -- JSON object, stored as written; hashed as stored
  actor     TEXT    NOT NULL,              -- 'human:<id>', 'agent:<id>' or 'system'
  at        TEXT    NOT NULL,              -- RFC 3339 UTC with milliseconds, e.g. 2026-12-16T09:00:00.000Z
  prev_hash TEXT,                          -- hash of the previous event in the same stream; NULL first
  hash      TEXT    NOT NULL               -- see docs/cli-contract.md#hash-chain
);

CREATE INDEX IF NOT EXISTS events_by_stream ON events (stream, seq);

-- A station completes at most once per item, and a gate is answered at most once per item.
-- Flows are acyclic in store version 1, so (item, station) is unique for these types.
CREATE UNIQUE INDEX IF NOT EXISTS events_once
  ON events (item_id, station, type)
  WHERE type IN ('station.completed', 'gate.answered');

-- Current controls. Every change is also appended to the 'controls' stream in events.
-- scope: 'global', 'domain:<name>' or 'item:<item_id>'. key: 'kill' or 'mode'.
-- value: kill -> 'on' | 'off'; mode -> 'shadow' | 'log' | 'enforce'.
-- No CHECK constraints on purpose: a malformed row must be readable so the runtime can deny on it.
CREATE TABLE IF NOT EXISTS controls (
  scope  TEXT NOT NULL,
  key    TEXT NOT NULL,
  value  TEXT NOT NULL,
  set_by TEXT NOT NULL,
  set_at TEXT NOT NULL,
  PRIMARY KEY (scope, key)
);

-- One row per lease name ('tick'). expires_at is Unix epoch milliseconds. A holder renews the
-- lease at least every TTL/3 while it works; an expired lease may be taken by anyone.
CREATE TABLE IF NOT EXISTS leases (
  name       TEXT    PRIMARY KEY,
  holder     TEXT    NOT NULL,
  expires_at INTEGER NOT NULL
);

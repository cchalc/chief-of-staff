// Settings from the environment (docs/cli-contract.md#environment). Read once at startup.
import { Context } from "effect"
import { homedir } from "node:os"
import { join } from "node:path"

export interface Settings {
  readonly home: string
  readonly domainPaths: ReadonlyArray<string>
  readonly provider: string
  readonly fakeDelayMs: number
  readonly fakeFail: boolean
  readonly leaseTtlMs: number
  readonly port: number
  readonly tickIntervalMs: number | null
  readonly agent: boolean
}

export class Env extends Context.Service<Env, Settings>()("cos/Env") {}

const num = (raw: string | undefined, fallback: number): number => {
  if (raw === undefined || raw.trim() === "") return fallback
  const n = Number(raw)
  return Number.isFinite(n) ? n : fallback
}

export function readSettings(source: Record<string, string | undefined> = process.env): Settings {
  const home = source["COS_HOME"] || join(source["HOME"] || homedir(), ".local", "state", "chief-of-staff")
  const paths = (source["COS_DOMAIN_PATHS"] || "./domains").split(":").filter((p) => p !== "")
  const tick = source["COS_TICK_INTERVAL_MS"]
  return {
    home,
    domainPaths: paths,
    provider: source["COS_MODEL_PROVIDER"] || "fake",
    fakeDelayMs: num(source["COS_FAKE_DELAY_MS"], 0),
    fakeFail: source["COS_FAKE_FAIL"] === "1",
    leaseTtlMs: num(source["COS_LEASE_TTL_S"], 30) * 1000,
    port: num(source["COS_PORT"], 7717),
    tickIntervalMs: tick === undefined || tick === "" ? null : num(tick, 0),
    agent: (source["COS_AGENT"] ?? "") !== ""
  }
}

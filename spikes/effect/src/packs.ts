// Loads domain packs from COS_DOMAIN_PATHS (I/O at the edge). Validates each against the repo's
// JSON Schema with ajv's 2020-12 build, then applies the runtime's structural checks. A failing
// pack fails the whole load, so no command ever runs against a partial set.
import Ajv2020 from "ajv/dist/2020.js"
import { Cron, Effect, Result } from "effect"
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs"
import { join } from "node:path"
import { parse as parseYaml } from "yaml"
import domainPackSchema from "../../../schemas/domain-pack.schema.json" with { type: "json" }
import { failure, isCosFailureValue, messageOf, type CosFailure } from "./failure.ts"
import { packProblems, type Pack } from "./core.ts"

export interface LoadedPack extends Pack {
  readonly dir: string
  readonly cron: ReadonlyArray<string>
  /** Null when valid; otherwise the first schema error, one sentence. */
  readonly intakeError: (payload: unknown) => string | null
}

export type PackSet = ReadonlyMap<string, LoadedPack>

const schemaAjv = new Ajv2020({ allErrors: true, strict: false })
const validatePackSchema = schemaAjv.compile(domainPackSchema)

const invalid = (message: string): CosFailure => failure("invalid", message)

const isCosFailure = isCosFailureValue

function loadOne(dirPath: string, dirName: string): LoadedPack {
  const file = join(dirPath, "domain.yaml")
  let raw: unknown
  try {
    raw = parseYaml(readFileSync(file, "utf8"))
  } catch (e) {
    throw invalid(`pack ${dirName}: domain.yaml does not parse (${(e as Error).message.split("\n")[0]})`)
  }
  if (!validatePackSchema(raw)) {
    const first = validatePackSchema.errors?.[0]
    const where = first ? `${first.instancePath || "/"} ${first.message ?? ""}`.trim() : "schema"
    throw invalid(`pack ${dirName} fails domain-pack.schema.json: ${where}`)
  }
  const pack = raw as unknown as Pack & {
    intake: object
    schedules?: ReadonlyArray<{ cron: string }>
  }
  const problems = packProblems(pack, dirName)
  const cron = (pack.schedules ?? []).map((s) => s.cron)
  for (const c of cron) {
    if (Result.isFailure(Cron.parse(c))) problems.push(`cron "${c}" does not parse`)
  }
  let intakeCheck: ReturnType<typeof schemaAjv.compile> | null = null
  try {
    intakeCheck = new Ajv2020({ allErrors: true, strict: false }).compile(pack.intake)
  } catch (e) {
    problems.push(`intake schema does not compile (${(e as Error).message.split("\n")[0]})`)
  }
  if (problems.length > 0) throw invalid(`pack ${dirName}: ${problems[0]}`)
  return {
    ...pack,
    dir: dirPath,
    cron,
    intakeError: (payload) => {
      if (!intakeCheck) return "intake schema is unavailable"
      if (intakeCheck(payload)) return null
      const e = intakeCheck.errors?.[0]
      return `payload ${e?.instancePath || "/"} ${e?.message ?? "does not match the intake schema"}`.trim()
    }
  }
}

/** Loads every pack under each COS_DOMAIN_PATHS directory, in order. Fails with exit 7 on any problem. */
export const loadPacks = (paths: ReadonlyArray<string>): Effect.Effect<PackSet, CosFailure> =>
  Effect.try({
    try: () => {
      const packs = new Map<string, LoadedPack>()
      for (const base of paths) {
        const root = base
        if (!existsSync(root) || !statSync(root).isDirectory()) {
          throw invalid(`COS_DOMAIN_PATHS entry "${base}" is not a directory`)
        }
        for (const name of readdirSync(root).sort()) {
          const dirPath = join(root, name)
          if (!statSync(dirPath).isDirectory() || !existsSync(join(dirPath, "domain.yaml"))) continue
          const pack = loadOne(dirPath, name)
          if (packs.has(pack.name)) throw invalid(`two packs are named "${pack.name}"`)
          packs.set(pack.name, pack)
        }
      }
      return packs as PackSet
    },
    catch: (e) => (isCosFailure(e) ? e : failure("internal", messageOf(e)))
  })

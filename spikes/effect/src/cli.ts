// The `cos` command line: argument parsing and dispatch onto the shared operations.
// Every command prints one JSON object (help is the only text output); errors go to stderr as JSON.
import { Effect } from "effect"
import { readFileSync } from "node:fs"
import type { Settings } from "./env.ts"
import { failure, type CosFailure } from "./failure.ts"
import { loadPacks, type PackSet } from "./packs.ts"
import { domainsOp, eventsOp, gateAnswerOp, gateListOp, intakeOp, setControlOp, statusOp, verifyOp } from "./ops.ts"
import { runTick } from "./tick.ts"

export const HELP = `usage: cos <command> [args]

  domains                              list loaded domain packs
  intake <domain> --payload <json|->   create an item
  status [<item_id>]                   one item, or all items newest first
  events <item_id>                     the item's event log
  tick [--domain <name>]               advance items once
  gate list [--domain <name>]          open gates
  gate approve|reject <item_id> --as <human> [--note <text>]
  kill on|off [--scope <scope>] --as <actor>
  mode shadow|log|enforce [--scope <scope>] --as <actor>
  verify                               check every hash chain
  daemon                               run schedules and REST on 127.0.0.1
  mcp                                  run the MCP server on stdio

environment: COS_HOME COS_DOMAIN_PATHS COS_MODEL_PROVIDER COS_FAKE_DELAY_MS COS_FAKE_FAIL
             COS_LEASE_TTL_S COS_PORT COS_TICK_INTERVAL_MS COS_AGENT
`

const VALUED = new Set(["--payload", "--as", "--note", "--scope", "--domain"])

export interface Parsed {
  readonly positional: ReadonlyArray<string>
  readonly flags: ReadonlyMap<string, string>
}

export function parseArgs(argv: ReadonlyArray<string>): Parsed {
  const positional: string[] = []
  const flags = new Map<string, string>()
  for (let i = 0; i < argv.length; i++) {
    const token = argv[i] ?? ""
    if (token.startsWith("--")) {
      if (!VALUED.has(token)) throw failure("usage", `unknown option ${token}`)
      const value = argv[i + 1]
      if (value === undefined) throw failure("usage", `${token} needs a value`)
      flags.set(token, value)
      i++
    } else {
      positional.push(token)
    }
  }
  return { positional, flags }
}

const readPayload = (raw: string) =>
  Effect.try({
    try: () => {
      const text = raw === "-" ? readFileSync(0, "utf8") : raw
      return JSON.parse(text) as unknown
    },
    catch: () => failure("usage", "--payload is not valid JSON")
  })

const usage = (message: string) => Effect.fail(failure("usage", message))

/** Runs one command and returns the JSON value it prints. Fails with CosFailure only. */
export function dispatch(argv: ReadonlyArray<string>, settings: Settings) {
  return Effect.gen(function*() {
    const [cmd, ...rest] = argv
    const args = yield* Effect.try({ try: () => parseArgs(rest), catch: (e) => e as CosFailure })
    const loadAll = (): Effect.Effect<PackSet, CosFailure> => loadPacks(settings.domainPaths)
    const pos = args.positional
    const flag = (name: string) => args.flags.get(name)

    switch (cmd) {
      case "domains":
        return yield* domainsOp(yield* loadAll())
      case "intake": {
        const domain = pos[0]
        const raw = flag("--payload")
        if (domain === undefined || raw === undefined) return yield* usage("intake <domain> --payload <json|->")
        const actor = settings.agent ? "agent:cli" : "human:cli"
        const payload = yield* readPayload(raw)
        return yield* intakeOp(yield* loadAll(), domain, payload, actor)
      }
      case "status":
        return yield* statusOp(yield* loadAll(), pos[0])
      case "events": {
        const id = pos[0]
        if (id === undefined) return yield* usage("events <item_id>")
        return yield* eventsOp(yield* loadAll(), id)
      }
      case "tick":
        return yield* runTick(yield* loadAll(), flag("--domain"))
      case "gate": {
        const sub = pos[0]
        if (sub === "list") return yield* gateListOp(yield* loadAll(), flag("--domain"))
        if (sub === "approve" || sub === "reject") {
          const id = pos[1]
          if (id === undefined) return yield* usage(`gate ${sub} <item_id> --as <human>`)
          return yield* gateAnswerOp(
            yield* loadAll(),
            settings,
            id,
            sub === "approve" ? "approved" : "rejected",
            flag("--as"),
            flag("--note")
          )
        }
        return yield* usage("gate list | gate approve|reject <item_id> --as <human>")
      }
      case "kill":
      case "mode": {
        const value = pos[0]
        if (value === undefined) return yield* usage(`${cmd} <value> --as <actor>`)
        // Kill and mode do not need healthy packs (stopping is always possible); with no packs the
        // agent's mode baseline is shadow, the strictest, so an agent can only tighten.
        const packs = yield* loadAll().pipe(Effect.catch(() => Effect.succeed(null)))
        return yield* setControlOp(packs, settings, cmd, value, flag("--scope"), flag("--as"))
      }
      case "verify":
        return yield* verifyOp()
      default:
        return yield* usage(cmd === undefined ? "no command given; try cos --help" : `unknown command ${cmd}`)
    }
  })
}

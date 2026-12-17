// Entry point for the `cos` binary. Builds the service layers from the environment, runs one command,
// prints its JSON on stdout (or the error on stderr) and exits with the contract's code.
import { Cause, Effect, Exit, Layer, Option } from "effect"
import { dispatch, HELP } from "./cli.ts"
import { readSettings, Env, type Settings } from "./env.ts"
import { EXIT, failure, isCosFailureValue, messageOf } from "./failure.ts"
import { ModelProvider } from "./model.ts"
import { Store } from "./store.ts"
import { runDaemon } from "./daemon.ts"
import { runMcp } from "./mcp.ts"

const layersFor = (settings: Settings) =>
  Layer.mergeAll(
    Layer.succeed(Env, settings),
    Store.layer(settings.home),
    ModelProvider.layer(settings)
  )

const write = (stream: NodeJS.WriteStream, text: string) =>
  new Promise<void>((resolve) => stream.write(text, () => resolve()))

async function finish(code: number): Promise<never> {
  process.exitCode = code
  process.exit(code)
}

async function main(): Promise<void> {
  const argv = process.argv.slice(2)
  if (argv.length === 0 || argv[0] === "--help" || argv[0] === "-h" || argv[0] === "help") {
    await write(process.stdout, HELP)
    return finish(0)
  }
  const settings = readSettings()
  const layer = layersFor(settings)

  if (argv[0] === "daemon") {
    const code = await Effect.runPromise(runDaemon(settings).pipe(Effect.provide(layer), Effect.map(() => 0), Effect.catch((e) => Effect.succeed(reportFailure(e)))))
    return finish(code)
  }
  if (argv[0] === "mcp") {
    const code = await Effect.runPromise(runMcp(settings).pipe(Effect.provide(layer), Effect.map(() => 0), Effect.catch((e) => Effect.succeed(reportFailure(e)))))
    return finish(code)
  }

  const exit = await Effect.runPromiseExit(dispatch(argv, settings).pipe(Effect.provide(layer)))
  if (Exit.isSuccess(exit)) {
    await write(process.stdout, `${JSON.stringify(exit.value)}\n`)
    return finish(0)
  }
  const failed = Cause.findErrorOption(exit.cause)
  const err: unknown = Option.isSome(failed) ? failed.value : Cause.squash(exit.cause)
  return finish(reportFailure(err))
}

/** Prints a failure as the contract's JSON error on stderr and returns its exit code. */
function reportFailure(err: unknown): number {
  const cos = isCosFailureValue(err) ? err : failure("internal", messageOf(err))
  process.stderr.write(`${JSON.stringify({ error: { code: cos.code, message: cos.message } })}\n`)
  return EXIT[cos.code]
}

void main()

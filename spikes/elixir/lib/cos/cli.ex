defmodule Cos.CLI do
  @moduledoc """
  The `cos` command line (docs/cli-contract.md). One JSON object on stdout per command, except
  `daemon` and `mcp`; errors as JSON on stderr with the contract's exit code.
  """

  alias Cos.{Env, Error, Ops, Store}

  @usage """
  usage: cos <command>
    domains
    intake <domain> --payload <json|->
    status [<item_id>]
    events <item_id>
    tick [--domain <name>]
    gate list [--domain <name>]
    gate approve|reject <item_id> --as <actor> [--note <text>]
    kill on|off [--scope <scope>] --as <actor>
    mode shadow|log|enforce [--scope <scope>] --as <actor>
    verify
    daemon
    mcp
  """

  def main do
    code = run(System.argv())
    System.halt(code)
  end

  @doc "Run one command and return its exit code. Prints the result or the error."
  def run(argv) do
    Cos.Boot.base!()

    case argv do
      [] ->
        IO.write(:stderr, @usage)
        2

      [help | _] when help in ["help", "--help", "-h"] ->
        IO.write(@usage)
        0

      _ ->
        try do
          dispatch(argv) |> finish()
        rescue
          e ->
            err = Error.new(:internal, Exception.message(e))
            report(err)
        end
    end
  end

  defp finish({:ok, :streamed}), do: 0
  defp finish({:ok, body}), do: print(body)
  defp finish({:error, %Error{} = err}), do: report(err)

  defp print(body) do
    IO.puts(Jason.encode!(body))
    0
  end

  defp report(%Error{} = err) do
    IO.puts(:stderr, Jason.encode!(Error.to_json(err)))
    Error.exit_code(err)
  end

  defp dispatch(argv) do
    {opts, pos, bad} =
      OptionParser.parse(argv,
        strict: [payload: :string, as: :string, note: :string, scope: :string, domain: :string]
      )

    cond do
      bad != [] ->
        {:error, Error.new(:usage, "unknown option #{elem(hd(bad), 0)}")}

      true ->
        route(pos, opts)
    end
  end

  defp route(["domains"], _), do: Ops.domains()

  defp route(["intake", domain], opts) do
    with :ok <- open_store(),
         {:ok, payload} <- payload(opts[:payload]) do
      Ops.intake(domain, payload)
    end
  end

  defp route(["status"], _), do: with(:ok <- open_store(), do: Ops.status_all())
  defp route(["status", id], _), do: with(:ok <- open_store(), do: Ops.status(id))
  defp route(["events", id], _), do: with(:ok <- open_store(), do: Ops.events(id))
  defp route(["verify"], _), do: with(:ok <- open_store(), do: Ops.verify())

  defp route(["tick"], opts), do: with(:ok <- open_store(), do: Ops.tick(domain: opts[:domain]))

  defp route(["gate", "list"], opts),
    do: with(:ok <- open_store(), do: Ops.gate_list(opts[:domain]))

  defp route(["gate", verb, id], opts) when verb in ["approve", "reject"] do
    with {:ok, as} <- required(opts, :as, "--as is required"),
         :ok <- open_store() do
      answer = if verb == "approve", do: :approved, else: :rejected
      Ops.answer_gate(answer, id, as, opts[:note])
    end
  end

  defp route(["kill", value], opts) when value in ["on", "off"] do
    with {:ok, as} <- required(opts, :as, "--as is required"),
         :ok <- open_store() do
      Ops.set_control("kill", value, opts[:scope] || "global", as)
    end
  end

  defp route(["mode", value], opts) when value in ["shadow", "log", "enforce"] do
    with {:ok, as} <- required(opts, :as, "--as is required"),
         :ok <- open_store() do
      Ops.set_control("mode", value, opts[:scope] || "global", as)
    end
  end

  defp route(["daemon"], _) do
    with :ok <- open_store() do
      Cos.Daemon.run()
    end
  end

  defp route(["mcp"], _) do
    with :ok <- open_store() do
      Cos.MCP.serve()
      {:ok, :streamed}
    end
  end

  defp route(_, _), do: {:error, Error.new(:usage, "unknown command; see cos --help")}

  defp open_store do
    Store.open!(Env.home())
    :ok
  end

  defp required(opts, key, message) do
    case opts[key] do
      nil -> {:error, Error.new(:usage, message)}
      value -> {:ok, value}
    end
  end

  defp payload(nil), do: {:error, Error.new(:usage, "--payload is required")}

  defp payload("-") do
    case IO.read(:stdio, :eof) do
      data when is_binary(data) -> decode_payload(data)
      _ -> {:error, Error.new(:usage, "could not read the payload from stdin")}
    end
  end

  defp payload(text), do: decode_payload(text)

  defp decode_payload(text) do
    case Jason.decode(text) do
      {:ok, value} -> {:ok, value}
      {:error, _} -> {:error, Error.new(:usage, "--payload is not valid JSON")}
    end
  end
end

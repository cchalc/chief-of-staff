defmodule Cos.Station do
  @moduledoc """
  Runs one station's work (the imperative part of a station run). Returns what to record.
  Gate stations never run here.
  """

  alias Cos.Core.{Pack, Template}

  @type outcome ::
          {:ok, %{output: term(), spend_usd: number()}} | :skipped | {:error, String.t()}

  @spec run(Pack.Station.t(), Pack.t(), map(), atom()) :: outcome()
  def run(%Pack.Station{kind: :deterministic}, _pack, _item, _mode),
    do: {:ok, %{output: "", spend_usd: 0}}

  def run(%Pack.Station{kind: :script, external: true}, _pack, _item, :log), do: :skipped

  def run(%Pack.Station{kind: :script} = station, pack, item, _mode),
    do: script(station, pack, item)

  def run(%Pack.Station{kind: :agent} = station, _pack, item, _mode) do
    prompt = Template.render(station.prompt, item.payload, item.outputs)
    Cos.Boot.apps!(:jido)

    case Jido.Exec.run(Cos.Agent.ModelAction, %{prompt: prompt}, %{},
           timeout: station.timeout_s * 1000,
           max_retries: 0
         ) do
      {:ok, %{text: text, spend_usd: spend}} -> {:ok, %{output: text, spend_usd: spend}}
      {:ok, %{} = result} -> {:ok, %{output: result[:text], spend_usd: result[:spend_usd] || 0}}
      {:error, reason} -> {:error, error_text(reason)}
    end
  end

  # argv from the pack directory; the item JSON arrives on stdin (passed via env and piped by sh).
  defp script(station, pack, item) do
    [exe | args] = station.command
    input = Jason.encode!(%{item_id: item.id, domain: pack.name, payload: item.payload})

    task =
      Task.async(fn ->
        System.cmd(
          "sh",
          ["-c", ~s(printf '%s' "$COS_ITEM_JSON" | exec "$0" "$@"), exe | args],
          cd: pack.dir,
          env: [{"COS_ITEM_JSON", input}],
          stderr_to_stdout: true
        )
      end)

    case Task.yield(task, station.timeout_s * 1000) || Task.shutdown(task, :brutal_kill) do
      {:ok, {out, 0}} -> {:ok, %{output: String.trim(out), spend_usd: 0}}
      {:ok, {out, code}} -> {:error, "script exited #{code}: #{String.trim(out)}"}
      nil -> {:error, "script timed out after #{station.timeout_s}s"}
    end
  end

  defp error_text(%{message: message}) when is_binary(message), do: message
  defp error_text(reason) when is_binary(reason), do: reason
  defp error_text(reason), do: inspect(reason)
end

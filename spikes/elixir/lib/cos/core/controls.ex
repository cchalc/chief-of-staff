defmodule Cos.Core.Controls do
  @moduledoc """
  Kill and mode controls (docs/cli-contract.md#controls). Pure.

  A row is `%{scope: String.t(), key: String.t(), value: String.t()}`. Any malformed row makes
  `parse_all/1` return an error, and the caller denies. Deny wins; a mode is the strictest of the
  pack default and every applicable mode row (shadow > log > enforce).
  """

  @modes %{"shadow" => :shadow, "log" => :log, "enforce" => :enforce}
  @rank %{shadow: 3, log: 2, enforce: 1}
  @item_scope ~r/^item:[A-Za-z0-9_-]+$/
  @domain_scope ~r/^domain:([a-z][a-z0-9_]*)$/

  @type scope :: :global | {:domain, String.t()} | {:item, String.t()}
  @type parsed :: %{scope: scope(), scope_text: String.t(), key: String.t(), value: term()}

  @spec parse_scope(String.t()) :: {:ok, scope()} | {:error, String.t()}
  def parse_scope("global"), do: {:ok, :global}

  def parse_scope(text) do
    cond do
      match = Regex.run(@domain_scope, text) -> {:ok, {:domain, Enum.at(match, 1)}}
      Regex.match?(@item_scope, text) -> {:ok, {:item, String.replace_prefix(text, "item:", "")}}
      true -> {:error, "unknown scope #{inspect(text)}"}
    end
  end

  @spec parse_row(map()) :: {:ok, parsed()} | {:error, String.t()}
  def parse_row(%{scope: scope_text, key: key, value: value}) do
    with {:ok, scope} <- parse_scope(scope_text),
         {:ok, value} <- parse_value(key, value) do
      {:ok, %{scope: scope, scope_text: scope_text, key: key, value: value}}
    else
      {:error, reason} -> {:error, "malformed control #{scope_text} #{key}=#{value}: #{reason}"}
    end
  end

  defp parse_value("kill", "on"), do: {:ok, :on}
  defp parse_value("kill", "off"), do: {:ok, :off}
  defp parse_value("kill", other), do: {:error, "kill must be on or off, not #{inspect(other)}"}

  defp parse_value("mode", value) do
    case Map.fetch(@modes, value) do
      {:ok, mode} -> {:ok, mode}
      :error -> {:error, "mode must be shadow, log or enforce, not #{inspect(value)}"}
    end
  end

  defp parse_value(key, _value), do: {:error, "unknown control key #{inspect(key)}"}

  @spec parse_all([map()]) :: {:ok, [parsed()]} | {:error, String.t()}
  def parse_all(rows) do
    Enum.reduce_while(rows, {:ok, []}, fn row, {:ok, acc} ->
      case parse_row(row) do
        {:ok, parsed} -> {:cont, {:ok, [parsed | acc]}}
        {:error, _} = err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      err -> err
    end
  end

  @doc "Scopes that apply to an item: global, its domain, and the item itself."
  @spec applies?(scope(), String.t(), String.t()) :: boolean()
  def applies?(:global, _domain, _item_id), do: true
  def applies?({:domain, d}, domain, _item_id), do: d == domain
  def applies?({:item, id}, _domain, item_id), do: id == item_id

  @doc """
  Effective controls for one item: `kill` is the scope text of an applicable kill-on (or nil), and
  `mode` is the strictest of the pack default and the applicable mode rows.
  """
  @spec effective([parsed()], atom(), String.t(), String.t()) :: %{
          kill: String.t() | nil,
          mode: atom()
        }
  def effective(rows, pack_mode, domain, item_id) do
    applicable = Enum.filter(rows, &applies?(&1.scope, domain, item_id))

    kill =
      Enum.find_value(applicable, fn
        %{key: "kill", value: :on, scope_text: text} -> text
        _ -> nil
      end)

    modes = [pack_mode | for(%{key: "mode", value: m} <- applicable, do: m)]
    %{kill: kill, mode: strictest(modes)}
  end

  @spec strictest([atom()]) :: atom()
  def strictest(modes), do: Enum.max_by(modes, &Map.fetch!(@rank, &1))

  @doc """
  The strictest mode an agent must not relax past: the pack defaults in scope plus the mode rows
  in scope. The caller passes the rows that apply to the scope (see `applies?/3`).
  """
  @spec floor_mode([parsed()], [atom()]) :: atom()
  def floor_mode(applicable_rows, default_modes) do
    applicable_rows
    |> Enum.filter(&(&1.key == "mode"))
    |> Enum.map(& &1.value)
    |> Kernel.++(default_modes)
    |> strictest()
  end

  @doc """
  May this actor set `key=value` at `scope`? Kill on is open to everyone (stopping is free). Kill
  off needs a human. A mode may be set by a human, or by an agent only if it is at least as strict
  as the floor.
  """
  @spec authorize(:human | :agent, String.t(), term(), atom()) :: :ok | {:refused, String.t()}
  def authorize(_actor, "kill", :on, _floor), do: :ok
  def authorize(:human, "kill", :off, _floor), do: :ok
  def authorize(:agent, "kill", :off, _floor), do: {:refused, "only a human may turn a kill off"}

  def authorize(:human, "mode", _mode, _floor), do: :ok

  def authorize(:agent, "mode", mode, floor) do
    if Map.fetch!(@rank, mode) >= Map.fetch!(@rank, floor),
      do: :ok,
      else: {:refused, "an agent may only tighten the mode (current floor: #{floor})"}
  end
end

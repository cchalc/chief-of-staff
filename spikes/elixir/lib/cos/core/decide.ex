defmodule Cos.Core.Decide do
  @moduledoc """
  The next action for one item (docs/cli-contract.md#item-lifecycle and #controls). Pure: the
  shell passes the item fold, the pack and the effective kill, and performs what comes back.

  A stale `running` attempt (only possible when this tick holds the lease) is abandoned, and the
  next attempt is started on the following decision.
  """

  alias Cos.Core.Item
  alias Cos.Core.Pack

  @type action ::
          :none
          | {:denied, String.t()}
          | {:abandon, String.t(), pos_integer()}
          | {:start, String.t(), pos_integer()}
          | {:open_gate, String.t()}
          | {:finish, :done | :rejected}
          | {:cap_failed, :spend | :attempts}

  @spec decide(Item.t(), Pack.t(), String.t() | nil) :: action()
  def decide(%Item{phase: phase}, _pack, _kill_scope) when phase in [:terminal, :gate_open],
    do: :none

  def decide(%Item{} = it, %Pack{} = pack, kill_scope) do
    cond do
      kill_scope != nil -> {:denied, kill_scope}
      it.phase == :running -> {:abandon, it.station, Map.fetch!(it.attempts, it.station)}
      it.phase == :ready -> start_or_gate(it, pack, it.station)
      it.phase == :finished -> next(it, pack)
    end
  end

  defp next(%Item{station: station, last_on: on} = it, pack) do
    case Enum.find(pack.transitions, &(&1.from == station and &1.on == on)) do
      %{to: to} when to in ["done", "rejected"] -> {:finish, String.to_atom(to)}
      %{to: to} -> start_or_gate(it, pack, to)
    end
  end

  defp start_or_gate(%Item{} = it, pack, station_id) do
    station = Map.fetch!(pack.stations, station_id)

    cond do
      it.spend_usd >= pack.max_spend_usd ->
        {:cap_failed, :spend}

      station.kind == :gate ->
        {:open_gate, station_id}

      Map.get(it.failures, station_id, 0) >= pack.max_attempts ->
        {:cap_failed, :attempts}

      true ->
        attempt = Map.get(it.attempts, station_id, 0) + 1
        {:start, station_id, attempt}
    end
  end
end

defmodule Cos.Core.Item do
  @moduledoc """
  An item's state as the fold of its events (ADR-0002). `new/1` starts from `item.received`;
  `transition/2` applies one event. Both are pure: no I/O, no clock.

  `phase` says what the next decision must consider; `state` is the public state from
  docs/cli-contract.md#item-lifecycle.
  """

  defstruct id: nil,
            domain: nil,
            station: nil,
            payload: %{},
            phase: :ready,
            state: :ready,
            last_on: nil,
            outputs: %{},
            attempts: %{},
            failures: %{},
            spend_usd: 0.0

  @type phase :: :ready | :running | :finished | :gate_open | :terminal
  @type t :: %__MODULE__{}

  @doc "The item after `item.received`. The event's station is the start station."
  @spec new(map()) :: t()
  def new(%{type: "item.received", item_id: id, domain: domain, station: station} = e) do
    %__MODULE__{id: id, domain: domain, station: station, payload: Map.get(e, :payload, %{})}
  end

  @doc "Apply one event (a map with :type, :station, :attempt and decoded :payload)."
  @spec transition(t(), map()) :: t()
  def transition(%__MODULE__{} = it, %{type: type} = e) do
    payload = Map.get(e, :payload, %{})

    case type do
      "station.started" ->
        %{
          it
          | phase: :running,
            station: e.station,
            attempts: Map.put(it.attempts, e.station, e.attempt)
        }

      "station.completed" ->
        %{
          it
          | phase: :finished,
            last_on: :completed,
            station: e.station,
            outputs: Map.put(it.outputs, e.station, payload["output"]),
            spend_usd: it.spend_usd + (payload["spend_usd"] || 0)
        }

      t when t in ["station.failed", "station.abandoned"] ->
        %{it | phase: :ready, failures: Map.update(it.failures, e.station, 1, &(&1 + 1))}

      "gate.opened" ->
        %{it | phase: :gate_open, state: :waiting_gate, station: e.station}

      "gate.answered" ->
        %{
          it
          | phase: :finished,
            state: :ready,
            last_on: answer(payload["answer"]),
            station: e.station
        }

      "item.done" ->
        %{it | phase: :terminal, state: :done}

      "item.rejected" ->
        %{it | phase: :terminal, state: :rejected}

      "item.failed" ->
        %{it | phase: :terminal, state: :failed}

      _other ->
        it
    end
  end

  defp answer("approved"), do: :approved
  defp answer("rejected"), do: :rejected
end

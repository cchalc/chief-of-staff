defmodule Cos.Tick do
  @moduledoc """
  One tick (docs/cli-contract.md#cos-tick): resolve controls (deny is free), take the lease, then
  advance every non-terminal, non-waiting item until it reaches a gate, a terminal state, a failure
  or a deny. The shell around `Cos.Core.Decide`: it reads, runs stations, and appends events.
  """

  alias Cos.Core.{Controls, Decide, Item}
  alias Cos.{Env, Error, Lease, Packs, Station, Store}

  @max_steps 500

  @spec run(keyword()) :: {:ok, map()} | {:error, Error.t()}
  def run(opts \\ []) do
    with {:ok, packs} <- Packs.load(),
         {:ok, packs} <- select(packs, opts[:domain]),
         {:ok, rows} <- load_controls(),
         :ok <- deny_global_kill(rows),
         {:ok, holder} <- acquire() do
      ttl = Env.lease_ttl_ms()
      beat = Lease.start_heartbeat(holder, ttl)

      try do
        tick_id = "tick_" <> Base.encode16(:crypto.strong_rand_bytes(6), case: :lower)

        shadow_tick? =
          Enum.all?(packs, &(Controls.effective(rows, &1.mode, &1.name, "").mode == :shadow))

        steps =
          Enum.reduce(packs, [], fn pack, acc ->
            for({id, domain} <- Store.items(), domain == pack.name, do: id)
            |> Enum.reduce(acc, fn id, acc ->
              {_item, acc} = drive_item(id, pack, rows, acc)
              acc
            end)
          end)

        steps = Enum.reverse(steps)

        unless shadow_tick? do
          Store.transaction(fn ->
            Store.append!(%{
              stream: "ticks",
              type: "tick.completed",
              actor: "system",
              payload: %{"tick_id" => tick_id, "steps" => steps}
            })
          end)
        end

        {:ok, %{"tick_id" => tick_id, "steps" => steps}}
      after
        Lease.stop_heartbeat(beat)
        Lease.release(holder)
      end
    end
  end

  defp select(packs, nil), do: {:ok, packs}

  defp select(packs, name) do
    case Enum.filter(packs, &(&1.name == name)) do
      [] -> {:error, Error.new(:not_found, "no domain named #{inspect(name)}")}
      picked -> {:ok, picked}
    end
  end

  defp load_controls do
    case Controls.parse_all(Store.control_rows()) do
      {:ok, rows} -> {:ok, rows}
      {:error, reason} -> {:error, Error.new(:denied, "controls cannot be read: " <> reason)}
    end
  end

  defp deny_global_kill(rows) do
    if Enum.any?(rows, &(&1.scope == :global and &1.key == "kill" and &1.value == :on)),
      do: {:error, Error.new(:denied, "a global kill is on")},
      else: :ok
  end

  defp acquire do
    case Lease.acquire(Env.lease_ttl_ms()) do
      {:ok, holder} -> {:ok, holder}
      {:error, :lease_held} -> {:error, Error.new(:lease_held, "another tick holds the lease")}
    end
  end

  # Advance one item until the decision is a stop. Returns the folded item and the steps (reversed).
  defp drive_item(id, pack, rows, steps) do
    events = Store.item_events(id)
    [received | rest] = events
    it = Enum.reduce(rest, Item.new(received), &Item.transition(&2, &1))
    loop(it, pack, rows, steps, 0)
  end

  defp loop(it, _pack, _rows, steps, n) when n >= @max_steps, do: {it, steps}

  defp loop(it, pack, rows, steps, n) do
    eff = Controls.effective(rows, pack.mode, pack.name, it.id)
    shadow? = eff.mode == :shadow

    case Decide.decide(it, pack, eff.kill) do
      :none ->
        {it, steps}

      action when shadow? ->
        {it, [step(it, planned_station(action, it), "planned") | steps]}

      {:denied, scope} ->
        it = append(it, "control.denied", it.station, nil, %{"scope" => scope})
        {it, [step(it, it.station, "denied") | steps]}

      {:abandon, station, attempt} ->
        it = append(it, "station.abandoned", station, attempt, %{})
        loop(it, pack, rows, [step(it, station, "abandoned") | steps], n + 1)

      {:start, station_id, attempt} ->
        it = append(it, "station.started", station_id, attempt, %{})
        station = Map.fetch!(pack.stations, station_id)

        case Station.run(station, pack, it, eff.mode) do
          {:ok, %{output: output, spend_usd: spend}} ->
            it =
              append(it, "station.completed", station_id, attempt, %{
                "output" => output,
                "spend_usd" => spend
              })

            loop(it, pack, rows, [step(it, station_id, "completed") | steps], n + 1)

          :skipped ->
            it = append(it, "station.completed", station_id, attempt, %{"skipped" => "mode=log"})
            loop(it, pack, rows, [step(it, station_id, "completed") | steps], n + 1)

          {:error, message} ->
            it = append(it, "station.failed", station_id, attempt, %{"error" => message})
            steps = [step(it, station_id, "failed") | steps]

            # A failure ends this item's run for the tick; only the cap can end the item now.
            case Decide.decide(it, pack, nil) do
              {:cap_failed, reason} ->
                it =
                  append(it, "item.failed", it.station, nil, %{"reason" => Atom.to_string(reason)})

                {it, [step(it, it.station, "failed") | steps]}

              _retry ->
                {it, steps}
            end
        end

      {:open_gate, station_id} ->
        it = append(it, "gate.opened", station_id, nil, %{})
        {it, [step(it, station_id, "gate_opened") | steps]}

      {:finish, :done} ->
        it = append(it, "item.done", it.station, nil, %{})
        {it, [step(it, it.station, "done") | steps]}

      {:finish, :rejected} ->
        it = append(it, "item.rejected", it.station, nil, %{})
        {it, [step(it, it.station, "rejected") | steps]}

      {:cap_failed, reason} ->
        it = append(it, "item.failed", it.station, nil, %{"reason" => Atom.to_string(reason)})
        {it, [step(it, it.station, "failed") | steps]}
    end
  end

  defp planned_station({:start, s, _}, _it), do: s
  defp planned_station({:abandon, s, _}, _it), do: s
  defp planned_station({:open_gate, s}, _it), do: s
  defp planned_station({:cap_failed, _}, it), do: it.station
  defp planned_station({:finish, _}, it), do: it.station
  defp planned_station({:denied, _}, it), do: it.station

  defp append(it, type, station, attempt, payload) do
    event =
      Store.transaction(fn ->
        Store.append!(%{
          stream: "item:" <> it.id,
          item_id: it.id,
          domain: it.domain,
          type: type,
          station: station,
          attempt: attempt,
          payload: payload,
          actor: "system"
        })
      end)
      |> case do
        {:ok, event} -> event
        {:error, err} -> raise "unexpected abort while appending #{type}: #{err.message}"
      end

    Item.transition(it, event)
  end

  defp step(it, station, result),
    do: %{"item_id" => it.id, "station" => station, "result" => result}
end

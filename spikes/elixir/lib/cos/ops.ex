defmodule Cos.Ops do
  @moduledoc """
  The operations every surface (CLI, REST, MCP) maps onto. Each returns `{:ok, map}` (the JSON
  body) or `{:error, %Cos.Error{}}`. No surface has a capability these lack (ADR-0002).
  """

  alias Cos.Core.{Controls, Item}
  alias Cos.{Env, Error, Packs, Store, Tick}

  @human ~r/^[a-z][a-z0-9_.-]*$/
  @agent_name ~r/^[A-Za-z0-9_.-]+$/

  # -- actors ---------------------------------------------------------------------------------

  @doc """
  Parse `--as`. With COS_AGENT set, the caller is an agent whatever `--as` says (the name is kept
  when it is usable, otherwise `cli`).
  """
  def parse_actor(as) do
    cond do
      Env.agent?() ->
        name =
          as |> strip_prefix() |> then(&if(Regex.match?(@agent_name, &1), do: &1, else: "cli"))

        {:ok, {:agent, name}}

      String.starts_with?(as, "agent:") and
          Regex.match?(@agent_name, String.replace_prefix(as, "agent:", "")) ->
        {:ok, {:agent, String.replace_prefix(as, "agent:", "")}}

      Regex.match?(@human, strip_prefix(as)) ->
        {:ok, {:human, strip_prefix(as)}}

      true ->
        {:error, Error.new(:usage, "--as must be a human id or agent:<name>")}
    end
  end

  defp strip_prefix("human:" <> rest), do: rest
  defp strip_prefix("agent:" <> rest), do: rest
  defp strip_prefix(other), do: other

  defp actor_text({:human, id}), do: "human:" <> id
  defp actor_text({:agent, name}), do: "agent:" <> name

  # -- domains and intake -----------------------------------------------------------------------

  def domains do
    with {:ok, packs} <- Packs.load() do
      {:ok,
       %{
         "domains" =>
           for(
             p <- packs,
             do: %{
               "name" => p.name,
               "version" => p.version,
               "mode" => Atom.to_string(p.mode),
               "path" => p.dir
             }
           )
       }}
    end
  end

  def intake(domain, payload) do
    with {:ok, pack} <- Packs.fetch(domain),
         :ok <- validate_payload(pack, payload) do
      id = "item_" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)

      {:ok, _} =
        Store.transaction(fn ->
          Store.append!(%{
            stream: "item:" <> id,
            item_id: id,
            domain: domain,
            type: "item.received",
            station: pack.start,
            actor: "human:cli",
            payload: payload
          })
        end)

      {:ok, %{"item_id" => id, "domain" => domain, "state" => "ready", "station" => pack.start}}
    end
  end

  defp validate_payload(pack, payload) do
    cond do
      not is_map(payload) ->
        {:error, Error.new(:invalid, "the intake payload must be a JSON object")}

      true ->
        schema = ExJsonSchema.Schema.resolve(pack.intake)

        case ExJsonSchema.Validator.validate(schema, payload) do
          :ok ->
            :ok

          {:error, errors} ->
            detail = Enum.map_join(errors, "; ", fn {msg, path} -> "#{path} #{msg}" end)
            {:error, Error.new(:invalid, "payload does not match the intake schema: #{detail}")}
        end
    end
  end

  # -- reads ----------------------------------------------------------------------------------

  def status(item_id) do
    case Store.item_events(item_id) do
      [] -> {:error, Error.new(:not_found, "no item #{item_id}")}
      events -> {:ok, status_json(fold(events))}
    end
  end

  def status_all do
    items =
      Store.items()
      |> Enum.reverse()
      |> Enum.map(fn {id, _domain} -> status_json(fold(Store.item_events(id))) end)

    {:ok, %{"items" => items}}
  end

  def events(item_id) do
    case Store.item_events(item_id) do
      [] -> {:error, Error.new(:not_found, "no item #{item_id}")}
      events -> {:ok, %{"events" => Enum.map(events, &event_json/1)}}
    end
  end

  def gate_list(domain \\ nil) do
    with {:ok, packs} <- Packs.load() do
      by_name = Map.new(packs, &{&1.name, &1})

      gates =
        Enum.flat_map(Store.items(), fn {id, dom} ->
          pack = Map.get(by_name, dom)
          it = fold(Store.item_events(id))

          if pack && it.state == :waiting_gate && (is_nil(domain) || dom == domain),
            do: [gate_json(id, dom, it, pack)],
            else: []
        end)

      {:ok, %{"gates" => gates}}
    end
  end

  defp gate_json(id, dom, it, pack) do
    gate = Map.fetch!(pack.stations, it.station)

    %{
      "item_id" => id,
      "domain" => dom,
      "station" => it.station,
      "ask" => gate.ask,
      "shows" => Map.new(gate.shows, &{&1, Map.get(it.outputs, &1)}),
      "approvers" => pack.approvers
    }
  end

  # -- gates (human only) --------------------------------------------------------------------

  @doc "Answer the open gate on an item. `answer` is :approved or :rejected."
  def answer_gate(answer, item_id, as, note) do
    with {:ok, actor} <- parse_actor(as),
         {:ok, packs} <- Packs.load() do
      by_name = Map.new(packs, &{&1.name, &1})

      result =
        Store.transaction(fn ->
          case Store.item_events(item_id) do
            [] ->
              Store.abort(Error.new(:not_found, "no item #{item_id}"))

            events ->
              it = fold(events)
              pack = Map.fetch!(by_name, it.domain)

              case authorize_answer(actor, it, pack) do
                {:refused, reason} ->
                  # Committed on purpose: the refusal is part of the record.
                  Store.append!(%{
                    stream: "item:" <> item_id,
                    item_id: item_id,
                    domain: it.domain,
                    type: "gate.refused",
                    station: it.station,
                    actor: actor_text(actor),
                    payload: %{"answer" => Atom.to_string(answer), "reason" => reason}
                  })

                  {:refused, Error.new(:refused, reason)}

                :gate_closed ->
                  Store.abort(Error.new(:not_found, "item #{item_id} has no open gate"))

                :ok ->
                  record_answer(it, pack, answer, actor, note)
              end
          end
        end)

      case result do
        {:ok, {:refused, err}} -> {:error, err}
        {:ok, body} -> {:ok, body}
        {:error, %Error{} = err} -> {:error, err}
      end
    end
  end

  defp authorize_answer({:agent, _}, _it, _pack), do: {:refused, "an agent may not answer a gate"}

  defp authorize_answer({:human, id}, it, pack) do
    cond do
      id not in pack.approvers -> {:refused, "#{id} is not an approver for #{pack.name}"}
      it.state != :waiting_gate -> :gate_closed
      true -> :ok
    end
  end

  defp record_answer(it, pack, answer, actor, note) do
    answer_text = Atom.to_string(answer)
    gate_station = it.station
    payload = %{"answer" => answer_text, "note" => note}

    Store.append!(%{
      stream: "item:" <> it.id,
      item_id: it.id,
      domain: it.domain,
      type: "gate.answered",
      station: gate_station,
      actor: actor_text(actor),
      payload: payload
    })
    |> then(fn ev -> Item.transition(it, ev) end)
    |> then(fn it ->
      case Enum.find(pack.transitions, &(&1.from == gate_station and &1.on == answer)) do
        %{to: "done"} -> append_terminal(it, "item.done", actor)
        %{to: "rejected"} -> append_terminal(it, "item.rejected", actor)
        _next -> it
      end
    end)
    |> then(fn it ->
      %{
        "item_id" => it.id,
        "station" => gate_station,
        "answer" => answer_text,
        "state" => state_text(it)
      }
    end)
  end

  defp append_terminal(it, type, actor) do
    ev =
      Store.append!(%{
        stream: "item:" <> it.id,
        item_id: it.id,
        domain: it.domain,
        type: type,
        station: it.station,
        actor: actor_text(actor),
        payload: %{}
      })

    Item.transition(it, ev)
  end

  # -- controls -------------------------------------------------------------------------------

  @doc "Set a kill or mode. scope is 'global', 'domain:<name>' or 'item:<id>'."
  def set_control(key, value, scope_text, as) do
    with {:ok, scope} <- parse_scope(scope_text),
         {:ok, actor} <- parse_actor(as),
         {:ok, packs} <- Packs.load(),
         :ok <- check_scope_exists(scope, scope_text, packs),
         {:ok, value} <- control_value(key, value) do
      result =
        Store.transaction(fn ->
          rows = Store.control_rows()

          case authorize_control(actor, key, value, scope, scope_text, rows, packs) do
            {:refused, err} ->
              Store.append!(%{
                stream: "controls",
                type: "control.refused",
                actor: actor_text(actor),
                payload: %{
                  "scope" => scope_text,
                  "key" => key,
                  "value" => value_text(value),
                  "reason" => err.message
                }
              })

              {:refused, err}

            :ok ->
              at = Cos.Clock.iso(Cos.Clock.now_ms())

              Store.append!(%{
                stream: "controls",
                type: "control.set",
                domain: domain_of(scope),
                actor: actor_text(actor),
                payload: %{"scope" => scope_text, "key" => key, "value" => value_text(value)}
              })

              Store.put_control!(scope_text, key, value_text(value), actor_text(actor), at)
              %{"scope" => scope_text, "key" => key, "value" => value_text(value)}
          end
        end)

      case result do
        {:ok, {:refused, err}} -> {:error, err}
        {:ok, body} -> {:ok, body}
      end
    end
  end

  defp parse_scope(text) do
    case Controls.parse_scope(text) do
      {:ok, scope} -> {:ok, scope}
      {:error, reason} -> {:error, Error.new(:usage, reason)}
    end
  end

  defp check_scope_exists(:global, _text, _packs), do: :ok

  defp check_scope_exists({:domain, name}, _text, packs) do
    if Enum.any?(packs, &(&1.name == name)),
      do: :ok,
      else: {:error, Error.new(:not_found, "no domain named #{inspect(name)}")}
  end

  defp check_scope_exists({:item, id}, _text, _packs) do
    if Store.item_events(id) != [],
      do: :ok,
      else: {:error, Error.new(:not_found, "no item #{id}")}
  end

  defp control_value("kill", v) when v in ["on", "off"], do: {:ok, String.to_atom(v)}

  defp control_value("mode", v) when v in ["shadow", "log", "enforce"],
    do: {:ok, String.to_atom(v)}

  defp control_value(key, v),
    do: {:error, Error.new(:usage, "#{key} cannot be set to #{inspect(v)}")}

  defp value_text(v), do: Atom.to_string(v)

  defp domain_of({:domain, name}), do: name
  defp domain_of(_), do: nil

  defp authorize_control(actor, key, value, scope, scope_text, rows, packs) do
    kind = if match?({:agent, _}, actor), do: :agent, else: :human

    cond do
      key == "kill" and value == :on ->
        :ok

      kind == :human and not Enum.any?(packs, &(actor_id(actor) in &1.approvers)) ->
        {:refused, Error.new(:refused, "#{actor_text(actor)} is not an approver")}

      true ->
        with {:ok, parsed} <- parse_or_refuse(rows) do
          applicable =
            Enum.filter(parsed, &Controls.applies?(&1.scope, domain_for(scope), item_for(scope)))

          defaults = for p <- packs, scope_covers?(scope, p.name, packs), do: p.mode
          floor = Controls.floor_mode(applicable, defaults)

          case Controls.authorize(kind, key, value, floor) do
            :ok -> :ok
            {:refused, reason} -> {:refused, Error.new(:refused, "#{reason} (#{scope_text})")}
          end
        end
    end
  end

  defp actor_id({:human, id}), do: id
  defp actor_id(_), do: nil

  defp parse_or_refuse(rows) do
    case Controls.parse_all(rows) do
      {:ok, parsed} -> {:ok, parsed}
      {:error, reason} -> {:refused, Error.new(:denied, "controls cannot be read: " <> reason)}
    end
  end

  defp domain_for({:domain, name}), do: name
  defp domain_for({:item, id}), do: id |> Store.item_events() |> domain_of_events()
  defp domain_for(:global), do: ""

  defp domain_of_events([%{domain: d} | _]), do: d
  defp domain_of_events(_), do: ""

  defp item_for({:item, id}), do: id
  defp item_for(_), do: ""

  defp scope_covers?(:global, _name, _packs), do: true
  defp scope_covers?({:domain, d}, name, _packs), do: d == name

  defp scope_covers?({:item, id}, name, _packs),
    do: domain_of_events(Store.item_events(id)) == name

  # -- verify ---------------------------------------------------------------------------------

  def verify do
    streams = Store.streams()

    Enum.reduce_while(streams, {:ok, 0}, fn stream, {:ok, count} ->
      events = Store.stream_events(stream)

      case check_chain(events, nil) do
        :ok ->
          {:cont, {:ok, count + length(events)}}

        {:bad, ev} ->
          {:halt,
           {:error,
            Error.new(:integrity, "event #{ev.seq} in stream #{stream} fails the hash chain")}}
      end
    end)
    |> case do
      {:ok, total} -> {:ok, %{"ok" => true, "streams" => length(streams), "events" => total}}
      err -> err
    end
  end

  defp check_chain([], _prev), do: :ok

  defp check_chain([ev | rest], prev) do
    if ev.prev_hash == prev and Cos.Core.Hash.event_hash(ev) == ev.hash,
      do: check_chain(rest, ev.hash),
      else: {:bad, ev}
  end

  # -- ticks ----------------------------------------------------------------------------------

  def tick(opts \\ []), do: Tick.run(opts)

  # -- helpers --------------------------------------------------------------------------------

  def fold([received | rest]) do
    Enum.reduce(rest, Item.new(received), &Item.transition(&2, &1))
  end

  defp state_text(it), do: Atom.to_string(it.state)

  defp status_json(it) do
    %{
      "item_id" => it.id,
      "domain" => it.domain,
      "state" => state_text(it),
      "station" => it.station,
      "outputs" => it.outputs,
      "attempts" => it.attempts,
      "spend_usd" => it.spend_usd
    }
  end

  defp event_json(e) do
    Map.take(e, [
      :seq,
      :stream,
      :item_id,
      :domain,
      :type,
      :station,
      :attempt,
      :payload,
      :actor,
      :at,
      :prev_hash,
      :hash
    ])
  end
end

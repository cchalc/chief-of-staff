defmodule Cos.Core.Pack do
  @moduledoc """
  A domain pack after validation (docs/cli-contract.md#domain-packs). Pure: it takes the parsed
  YAML map. It checks what schemas/domain-pack.schema.json expresses and the graph checks the
  schema cannot (declared stations, reachability, acyclic flow, gate and completion transitions,
  `shows` ordering, template references).
  """

  alias Cos.Core.Template

  defmodule Station do
    @moduledoc false
    @enforce_keys [:id, :kind]
    defstruct [
      :id,
      :kind,
      :action,
      :command,
      :prompt,
      :ask,
      timeout_s: 60,
      external: true,
      shows: []
    ]
  end

  @enforce_keys [:name, :version, :description, :mode, :approvers, :max_attempts, :max_spend_usd]
  defstruct [
    :name,
    :version,
    :description,
    :mode,
    :approvers,
    :max_attempts,
    :max_spend_usd,
    :intake,
    :start,
    :dir,
    stations: %{},
    transitions: [],
    schedules: []
  ]

  @type t :: %__MODULE__{}

  @top_keys ~w(name version description mode approvers caps intake stations flow schedules)
  @required_keys ~w(name version description mode approvers caps intake stations flow)
  @reserved ~w(intake done rejected failed)
  @terminal ~w(done rejected)
  @id_re ~r/^[a-z][a-z0-9_]*$/
  @approver_re ~r/^[a-z][a-z0-9_.-]*$/
  @cron_re ~r/^\S+ \S+ \S+ \S+ \S+$/
  @kinds ~w(deterministic script agent gate)
  @answers ~w(completed approved rejected)

  @doc "Validate a parsed pack. `dir_name` is the pack directory's name; `dir` its absolute path."
  @spec parse(term(), String.t(), String.t()) :: {:ok, t()} | {:error, String.t()}
  def parse(raw, dir_name, dir) when is_map(raw) do
    with :ok <- known_keys(raw),
         {:ok, name} <- name(raw, dir_name),
         {:ok, version} <- positive_int(raw["version"], "version"),
         {:ok, description} <- description(raw["description"]),
         {:ok, mode} <- mode(raw["mode"], "mode"),
         {:ok, approvers} <- approvers(raw["approvers"]),
         {:ok, max_attempts, max_spend} <- caps(raw["caps"]),
         {:ok, intake} <- intake(raw["intake"]),
         {:ok, stations} <- stations(raw["stations"]),
         {:ok, start, transitions} <- flow(raw["flow"], stations),
         {:ok, schedules} <- schedules(raw["schedules"] || []),
         :ok <- graph(start, transitions, stations),
         :ok <- templates_and_shows(stations, transitions, payload_fields(intake)) do
      {:ok,
       %__MODULE__{
         name: name,
         version: version,
         description: description,
         mode: mode,
         approvers: approvers,
         max_attempts: max_attempts,
         max_spend_usd: max_spend,
         intake: intake,
         start: start,
         dir: dir,
         stations: stations,
         transitions: transitions,
         schedules: schedules
       }}
    end
  end

  def parse(_raw, _dir_name, _dir), do: {:error, "the pack must be a YAML mapping"}

  defp known_keys(raw) do
    missing = @required_keys -- Map.keys(raw)
    unknown = Map.keys(raw) -- @top_keys

    cond do
      missing != [] -> {:error, "missing key(s): #{Enum.join(missing, ", ")}"}
      unknown != [] -> {:error, "unknown key(s): #{Enum.join(unknown, ", ")}"}
      true -> :ok
    end
  end

  defp name(raw, dir_name) do
    name = raw["name"]

    cond do
      not is_binary(name) or not Regex.match?(@id_re, name) or name in @reserved ->
        {:error, "name must be a station-style id that is not reserved"}

      name != dir_name ->
        {:error, "name #{inspect(name)} must equal the directory name #{inspect(dir_name)}"}

      true ->
        {:ok, name}
    end
  end

  defp positive_int(v, _label) when is_integer(v) and v >= 1, do: {:ok, v}
  defp positive_int(_v, label), do: {:error, "#{label} must be an integer >= 1"}

  defp description(d) when is_binary(d) and byte_size(d) in 1..200, do: {:ok, d}
  defp description(_), do: {:error, "description must be a string of 1 to 200 characters"}

  defp mode(m, _label) when m in ~w(shadow log enforce), do: {:ok, String.to_atom(m)}
  defp mode(_m, label), do: {:error, "#{label} must be shadow, log or enforce"}

  defp approvers(list) when is_list(list) and list != [] do
    valid? =
      Enum.all?(list, fn a ->
        is_binary(a) and Regex.match?(@approver_re, a) and not String.starts_with?(a, "agent")
      end)

    cond do
      not valid? -> {:error, "approvers must be human ids that do not start with 'agent'"}
      length(Enum.uniq(list)) != length(list) -> {:error, "approvers must be unique"}
      true -> {:ok, list}
    end
  end

  defp approvers(_), do: {:error, "approvers must be a non-empty list"}

  defp caps(%{"max_attempts" => a, "max_spend_usd" => s} = caps) when map_size(caps) == 2 do
    cond do
      not (is_integer(a) and a in 1..10) ->
        {:error, "caps.max_attempts must be an integer from 1 to 10"}

      not (is_number(s) and s >= 0) ->
        {:error, "caps.max_spend_usd must be a number >= 0"}

      true ->
        {:ok, a, s * 1.0}
    end
  end

  defp caps(_), do: {:error, "caps must have exactly max_attempts and max_spend_usd"}

  # The intake schema is checked by compiling it; the raw map is kept for payload validation.
  defp intake(schema) when is_map(schema) do
    _resolved = ExJsonSchema.Schema.resolve(schema)
    {:ok, schema}
  rescue
    e -> {:error, "intake is not a usable JSON Schema: #{Exception.message(e)}"}
  end

  defp intake(_), do: {:error, "intake must be a JSON Schema object"}

  defp stations(list) when is_list(list) and list != [] do
    with {:ok, stations} <- collect_stations(list),
         :ok <- ids_unique(list) do
      {:ok, Map.new(stations, &{&1.id, &1})}
    end
  end

  defp stations(_), do: {:error, "stations must be a non-empty list"}

  defp ids_unique(list) do
    ids = Enum.map(list, & &1["id"])

    if length(Enum.uniq(ids)) == length(ids),
      do: :ok,
      else: {:error, "station ids must be unique"}
  end

  defp collect_stations(list) do
    Enum.reduce_while(list, {:ok, []}, fn raw, {:ok, acc} ->
      case station(raw) do
        {:ok, s} -> {:cont, {:ok, [s | acc]}}
        {:error, _} = err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      err -> err
    end
  end

  defp station(%{"id" => id, "kind" => kind} = raw) when is_binary(id) and kind in @kinds do
    cond do
      not Regex.match?(@id_re, id) or id in @reserved ->
        {:error, "station id #{inspect(id)} is not a valid id"}

      not (is_nil(raw["timeout_s"]) or
               (is_integer(raw["timeout_s"]) and raw["timeout_s"] in 1..3600)) ->
        {:error, "station #{id}: timeout_s must be an integer from 1 to 3600"}

      true ->
        typed_station(raw, id, String.to_atom(kind))
    end
  end

  defp station(%{"id" => id}), do: {:error, "station #{inspect(id)} needs a valid id and kind"}
  defp station(_), do: {:error, "every station needs an id and a kind"}

  defp typed_station(raw, id, :deterministic) do
    if raw["action"] == "noop" and only?(raw, ~w(id kind timeout_s action)) do
      {:ok, base(raw, id, :deterministic, action: "noop")}
    else
      {:error, "station #{id}: a deterministic station needs action noop and no other keys"}
    end
  end

  defp typed_station(raw, id, :script) do
    cmd = raw["command"]

    cond do
      not only?(raw, ~w(id kind timeout_s command external)) ->
        {:error, "station #{id}: unknown key for a script station"}

      not (is_list(cmd) and cmd != [] and Enum.all?(cmd, &(is_binary(&1) and &1 != ""))) ->
        {:error, "station #{id}: command must be a non-empty argv list of strings"}

      not (is_nil(raw["external"]) or is_boolean(raw["external"])) ->
        {:error, "station #{id}: external must be a boolean"}

      true ->
        {:ok, base(raw, id, :script, command: cmd, external: raw["external"] != false)}
    end
  end

  defp typed_station(raw, id, :agent) do
    prompt = raw["prompt"]

    cond do
      not only?(raw, ~w(id kind timeout_s prompt)) ->
        {:error, "station #{id}: unknown key for an agent station"}

      not (is_binary(prompt) and prompt != "") ->
        {:error, "station #{id}: an agent station needs a non-empty prompt"}

      true ->
        {:ok, base(raw, id, :agent, prompt: prompt)}
    end
  end

  defp typed_station(raw, id, :gate) do
    ask = raw["ask"]
    shows = raw["shows"] || []

    cond do
      not only?(raw, ~w(id kind timeout_s ask shows)) ->
        {:error, "station #{id}: unknown key for a gate station"}

      not (is_binary(ask) and ask != "") ->
        {:error, "station #{id}: a gate needs a non-empty ask"}

      not (is_list(shows) and Enum.all?(shows, &(is_binary(&1) and Regex.match?(@id_re, &1)))) ->
        {:error, "station #{id}: shows must be a list of station ids"}

      true ->
        {:ok, base(raw, id, :gate, ask: ask, shows: shows)}
    end
  end

  defp base(raw, id, kind, extra) do
    struct!(Station, [id: id, kind: kind, timeout_s: raw["timeout_s"] || 60] ++ extra)
  end

  defp only?(raw, allowed), do: Enum.all?(Map.keys(raw), &(&1 in allowed))

  defp flow(%{"start" => start, "transitions" => transitions}, stations)
       when is_list(transitions) and transitions != [] do
    cond do
      not (is_binary(start) and Map.has_key?(stations, start)) ->
        {:error, "flow.start must name a declared station"}

      true ->
        with {:ok, ts} <- parse_transitions(transitions, stations), do: {:ok, start, ts}
    end
  end

  defp flow(_, _), do: {:error, "flow needs start and a non-empty transitions list"}

  defp parse_transitions(list, stations) do
    Enum.reduce_while(list, {:ok, []}, fn t, {:ok, acc} ->
      case transition(t, stations) do
        {:ok, tr} -> {:cont, {:ok, [tr | acc]}}
        {:error, _} = err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      err -> err
    end
  end

  defp transition(%{"from" => from, "on" => on, "to" => to} = t, stations)
       when map_size(t) == 3 do
    cond do
      not Map.has_key?(stations, from) ->
        {:error, "transition from undeclared station #{inspect(from)}"}

      on not in @answers ->
        {:error, "transition on must be completed, approved or rejected"}

      not (Map.has_key?(stations, to) or to in @terminal) ->
        {:error, "transition to undeclared station #{inspect(to)}"}

      true ->
        {:ok, %{from: from, on: String.to_atom(on), to: to}}
    end
  end

  defp transition(_, _), do: {:error, "each transition needs exactly from, on and to"}

  defp schedules(list) when is_list(list) do
    Enum.reduce_while(list, {:ok, []}, fn
      %{"cron" => cron} = s, {:ok, acc} when map_size(s) == 1 and is_binary(cron) ->
        if Regex.match?(@cron_re, cron),
          do: {:cont, {:ok, [cron | acc]}},
          else: {:halt, {:error, "schedule cron must have five fields"}}

      _, _ ->
        {:halt, {:error, "each schedule needs exactly one cron string"}}
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      err -> err
    end
  end

  defp schedules(_), do: {:error, "schedules must be a list"}

  # Graph checks: every station reachable from start, no cycles, gate and completion shapes.
  defp graph(start, transitions, stations) do
    succ = successors(transitions)

    with :ok <- gate_and_completion_shapes(transitions, stations),
         :ok <- reachable(start, succ, stations),
         :ok <- acyclic(succ, Map.keys(stations)) do
      :ok
    end
  end

  defp successors(transitions) do
    Enum.reduce(transitions, %{}, fn t, acc ->
      Map.update(acc, t.from, [t.to], &[t.to | &1])
    end)
  end

  defp gate_and_completion_shapes(transitions, stations) do
    Enum.find_value(Map.values(stations), :ok, fn station ->
      outgoing = Enum.filter(transitions, &(&1.from == station.id))
      ons = outgoing |> Enum.map(& &1.on) |> Enum.sort()

      cond do
        station.kind == :gate and ons != [:approved, :rejected] ->
          {:error, "gate #{station.id} needs exactly an approved and a rejected transition"}

        station.kind != :gate and ons != [:completed] ->
          {:error, "station #{station.id} needs exactly one completed transition"}

        true ->
          nil
      end
    end)
    |> case do
      :ok -> :ok
      err -> err
    end
  end

  defp reachable(start, succ, stations) do
    seen = walk([start], succ, MapSet.new())

    case Enum.find(Map.keys(stations), &(not MapSet.member?(seen, &1))) do
      nil -> :ok
      id -> {:error, "station #{id} is not reachable from flow.start"}
    end
  end

  defp walk([], _succ, seen), do: seen

  defp walk([node | rest], succ, seen) do
    if MapSet.member?(seen, node) or node in @terminal do
      walk(rest, succ, seen)
    else
      walk(Map.get(succ, node, []) ++ rest, succ, MapSet.put(seen, node))
    end
  end

  defp acyclic(succ, ids) do
    Enum.reduce_while(ids, {:ok, MapSet.new()}, fn id, {:ok, done} ->
      case dfs(id, succ, [], done) do
        {:ok, done} -> {:cont, {:ok, done}}
        {:cycle, node} -> {:halt, {:cycle, node}}
      end
    end)
    |> case do
      {:ok, _} -> :ok
      {:cycle, node} -> {:error, "the flow has a cycle through station #{node}"}
    end
  end

  defp dfs(node, succ, stack, done) do
    cond do
      node in stack -> {:cycle, node}
      MapSet.member?(done, node) or node in @terminal -> {:ok, done}
      true -> dfs_children(node, Map.get(succ, node, []), succ, [node | stack], done)
    end
  end

  defp dfs_children(node, children, succ, stack, done) do
    Enum.reduce_while(children, {:ok, done}, fn child, {:ok, d} ->
      case dfs(child, succ, stack, d) do
        {:ok, d2} -> {:cont, {:ok, d2}}
        cycle -> {:halt, cycle}
      end
    end)
    |> case do
      {:ok, d} -> {:ok, MapSet.put(d, node)}
      cycle -> cycle
    end
  end

  # Templates may only reference the intake payload and outputs of stations that precede them;
  # `shows` may only name stations that precede the gate.
  defp templates_and_shows(stations, transitions, fields) do
    preds = predecessors(transitions)

    Enum.reduce_while(Map.values(stations), :ok, fn station, :ok ->
      ancestors = ancestors(station.id, preds)

      case check_station_refs(station, ancestors, stations, fields) do
        :ok -> {:cont, :ok}
        err -> {:halt, err}
      end
    end)
  end

  defp check_station_refs(%{kind: :agent, prompt: prompt} = s, ancestors, _stations, fields) do
    case Template.check(prompt, fields, ancestors) do
      :ok -> :ok
      {:error, reason} -> {:error, "station #{s.id}: #{reason}"}
    end
  end

  defp check_station_refs(%{kind: :gate, shows: shows} = s, ancestors, _stations, _fields) do
    case Enum.find(shows, &(&1 not in ancestors)) do
      nil -> :ok
      id -> {:error, "gate #{s.id} shows #{id}, which does not precede it"}
    end
  end

  defp check_station_refs(_s, _ancestors, _stations, _fields), do: :ok

  defp payload_fields(intake), do: intake |> Map.get("properties", %{}) |> Map.keys()

  defp predecessors(transitions) do
    Enum.reduce(transitions, %{}, fn t, acc -> Map.update(acc, t.to, [t.from], &[t.from | &1]) end)
  end

  defp ancestors(id, preds) do
    walk_back(Map.get(preds, id, []), preds, MapSet.new()) |> MapSet.to_list()
  end

  defp walk_back([], _preds, seen), do: seen

  defp walk_back([node | rest], preds, seen) do
    if MapSet.member?(seen, node),
      do: walk_back(rest, preds, seen),
      else: walk_back(Map.get(preds, node, []) ++ rest, preds, MapSet.put(seen, node))
  end
end

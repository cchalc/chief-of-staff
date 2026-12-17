defmodule Cos.Store do
  @moduledoc """
  The imperative shell over cos.db: schema, transactions, the hash-chained append and reads.
  The DDL is embedded from schemas/store.sql at compile time, unchanged.
  """

  alias Cos.Core.Hash
  alias Cos.{Clock, Error, Repo}

  @store_sql_path Path.expand("../../../../schemas/store.sql", __DIR__)
  @external_resource @store_sql_path
  @store_sql File.read!(@store_sql_path)

  @event_columns "seq, stream, item_id, domain, type, station, attempt, payload, actor, at, " <>
                   "prev_hash, hash"

  @doc "Start the repo on $COS_HOME/cos.db and make sure the schema is at version 1."
  def open!(home) do
    File.mkdir_p!(home)

    {:ok, _} =
      Supervisor.start_child(
        Cos.Supervisor,
        {Repo, [database: Path.join(home, "cos.db"), pool_size: 1, busy_timeout: 5_000]}
      )

    ensure_schema!()
    :ok
  end

  defp ensure_schema! do
    {:ok, _} =
      Repo.transaction(
        fn ->
          case scalar("PRAGMA user_version") do
            0 ->
              # journal_mode is set on every connection by the adapter (WAL), so that one
              # pragma is skipped here: WAL cannot be changed inside a transaction.
              for stmt <- statements(@store_sql),
                  not String.starts_with?(stmt, "PRAGMA journal_mode") do
                Ecto.Adapters.SQL.query!(Repo, stmt, [])
              end

              Ecto.Adapters.SQL.query!(Repo, "PRAGMA user_version = 1", [])

            1 ->
              :ok

            other ->
              raise "store version #{other} is newer than this runtime (1)"
          end
        end,
        mode: :immediate
      )

    :ok
  end

  defp statements(sql) do
    sql
    |> String.split("\n")
    |> Enum.map_join("\n", &Regex.replace(~r/--.*$/, &1, ""))
    |> String.split(";")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp scalar(sql) do
    %{rows: [[value]]} = Ecto.Adapters.SQL.query!(Repo, sql, [])
    value
  end

  @doc """
  Run `fun` in an immediate transaction. Returns `{:ok, value}`, or `{:error, error}` when `fun`
  called `abort/1`. Anything else that raises rolls back and propagates (exit 1).
  """
  def transaction(fun) do
    Repo.transaction(fun, mode: :immediate)
  end

  @doc "Roll back the surrounding transaction with a contract error."
  def abort(%Error{} = err), do: Repo.rollback(err)

  @doc """
  Append one event. Must run inside `transaction/1` so the prev_hash read and the insert are
  serialised. attrs: stream, item_id, domain, type, station, attempt, payload (map), actor.
  """
  def append!(attrs) do
    at = Clock.iso(Clock.now_ms())
    payload_raw = Jason.encode!(attrs.payload)

    prev_hash =
      case Ecto.Adapters.SQL.query!(
             Repo,
             "SELECT hash FROM events WHERE stream = ?1 ORDER BY seq DESC LIMIT 1",
             [attrs.stream]
           ) do
        %{rows: [[hash]]} -> hash
        %{rows: []} -> nil
      end

    base = %{
      stream: attrs.stream,
      item_id: attrs[:item_id],
      domain: attrs[:domain],
      type: attrs.type,
      station: attrs[:station],
      attempt: attrs[:attempt],
      payload_raw: payload_raw,
      actor: attrs.actor,
      at: at,
      prev_hash: prev_hash
    }

    hash = Hash.event_hash(base)

    %{rows: [[seq]]} =
      Ecto.Adapters.SQL.query!(
        Repo,
        """
        INSERT INTO events
          (stream, item_id, domain, type, station, attempt, payload, actor, at, prev_hash, hash)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11) RETURNING seq
        """,
        [
          base.stream,
          base.item_id,
          base.domain,
          base.type,
          base.station,
          base.attempt,
          payload_raw,
          base.actor,
          at,
          prev_hash,
          hash
        ]
      )

    Map.merge(base, %{seq: seq, hash: hash, payload: attrs.payload})
  end

  @doc "Events of a stream in seq order, decoded."
  def stream_events(stream) do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        Repo,
        "SELECT #{@event_columns} FROM events WHERE stream = ?1 ORDER BY seq",
        [stream]
      )

    Enum.map(rows, &decode/1)
  end

  def item_events(item_id), do: stream_events("item:" <> item_id)

  @doc "Every item as {item_id, domain}, oldest first."
  def items do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        Repo,
        "SELECT item_id, domain FROM events WHERE type = 'item.received' ORDER BY seq",
        []
      )

    Enum.map(rows, fn [id, domain] -> {id, domain} end)
  end

  def streams do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(Repo, "SELECT DISTINCT stream FROM events ORDER BY stream", [])

    Enum.map(rows, fn [s] -> s end)
  end

  def control_rows do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(Repo, "SELECT scope, key, value, set_by, set_at FROM controls", [])

    Enum.map(rows, fn [scope, key, value, set_by, set_at] ->
      %{scope: scope, key: key, value: value, set_by: set_by, set_at: set_at}
    end)
  end

  def put_control!(scope, key, value, actor, at) do
    Ecto.Adapters.SQL.query!(
      Repo,
      """
      INSERT INTO controls (scope, key, value, set_by, set_at) VALUES (?1, ?2, ?3, ?4, ?5)
      ON CONFLICT(scope, key) DO UPDATE SET
        value = excluded.value, set_by = excluded.set_by, set_at = excluded.set_at
      """,
      [scope, key, value, actor, at]
    )

    :ok
  end

  defp decode([
         seq,
         stream,
         item_id,
         domain,
         type,
         station,
         attempt,
         payload_raw,
         actor,
         at,
         prev_hash,
         hash
       ]) do
    %{
      seq: seq,
      stream: stream,
      item_id: item_id,
      domain: domain,
      type: type,
      station: station,
      attempt: attempt,
      payload_raw: payload_raw,
      payload: Jason.decode!(payload_raw),
      actor: actor,
      at: at,
      prev_hash: prev_hash,
      hash: hash
    }
  end
end

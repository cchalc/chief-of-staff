defmodule Cos.Lease do
  @moduledoc """
  The tick lease (schemas/store.sql, `leases`). A holder takes it when it is free or expired, and
  renews it at least every TTL/3 while it works. A killed holder's lease expires on its own.
  """

  alias Cos.{Clock, Repo}

  @doc "Take the tick lease. {:ok, holder} or {:error, :lease_held}."
  def acquire(ttl_ms) do
    holder = "tick-" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
    now = Clock.now_ms()

    %{num_rows: rows} =
      Ecto.Adapters.SQL.query!(
        Repo,
        """
        INSERT INTO leases (name, holder, expires_at) VALUES ('tick', ?1, ?2)
        ON CONFLICT(name) DO UPDATE SET holder = excluded.holder, expires_at = excluded.expires_at
        WHERE leases.expires_at < ?3 OR leases.holder = excluded.holder
        """,
        [holder, now + ttl_ms, now]
      )

    if rows == 1, do: {:ok, holder}, else: {:error, :lease_held}
  end

  def renew(holder, ttl_ms) do
    Ecto.Adapters.SQL.query!(
      Repo,
      "UPDATE leases SET expires_at = ?1 WHERE name = 'tick' AND holder = ?2",
      [Clock.now_ms() + ttl_ms, holder]
    )

    :ok
  end

  def release(holder) do
    Ecto.Adapters.SQL.query!(Repo, "DELETE FROM leases WHERE name = 'tick' AND holder = ?1", [
      holder
    ])

    :ok
  end

  @doc """
  Renew in a separate process every TTL/3. Deliberately unlinked: killing it must not take the
  tick down with it (the tick stops it explicitly).
  """
  def start_heartbeat(holder, ttl_ms) do
    spawn(fn -> beat(holder, ttl_ms) end)
  end

  def stop_heartbeat(pid), do: Process.exit(pid, :kill)

  defp beat(holder, ttl_ms) do
    Process.sleep(max(div(ttl_ms, 3), 20))

    try do
      renew(holder, ttl_ms)
    rescue
      e -> IO.puts(:stderr, "cos: lease renewal failed: #{Exception.message(e)}")
    end

    beat(holder, ttl_ms)
  end
end

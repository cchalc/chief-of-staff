defmodule Cos.Daemon do
  @moduledoc """
  `cos daemon` (docs/cli-contract.md#cos-daemon): Oban (Lite engine, cron plugin) ticks each domain
  on its pack schedules, an optional interval ticker serves COS_TICK_INTERVAL_MS, and Bandit serves
  REST on 127.0.0.1. Runs until SIGTERM/SIGINT.
  """

  alias Cos.{Env, Packs}

  def run do
    with {:ok, packs} <- Packs.load() do
      Cos.Boot.apps!([:oban, :bandit])
      start_oban(packs)
      start_rest()
      if interval = Env.tick_interval_ms(), do: start_ticker(interval)

      IO.puts(Jason.encode!(%{"ready" => true, "port" => Env.port()}))
      Process.sleep(:infinity)
    end
  end

  defp start_oban(packs) do
    oban_db = Path.join(Env.home(), "oban.db")

    {:ok, _} =
      Supervisor.start_child(
        Cos.Supervisor,
        {Cos.ObanRepo, [database: oban_db, pool_size: 1, busy_timeout: 5_000]}
      )

    Ecto.Migrator.run(Cos.ObanRepo, [{1, Cos.ObanMigration}], :up, all: true, log: false)

    crontab =
      for pack <- packs, cron <- pack.schedules do
        {cron, Cos.Workers.Tick, args: %{"domain" => pack.name}}
      end

    {:ok, _} =
      Supervisor.start_child(
        Cos.Supervisor,
        {Oban,
         name: Cos.Oban,
         repo: Cos.ObanRepo,
         engine: Oban.Engines.Lite,
         queues: [tick: 1],
         plugins: [{Oban.Plugins.Cron, crontab: crontab}]}
      )
  end

  defp start_rest do
    {:ok, _} =
      Supervisor.start_child(
        Cos.Supervisor,
        {Bandit, plug: Cos.REST, scheme: :http, ip: {127, 0, 0, 1}, port: Env.port()}
      )
  end

  defp start_ticker(interval) do
    {:ok, _} = Supervisor.start_child(Cos.Supervisor, {Cos.Daemon.Ticker, interval})
  end
end

defmodule Cos.Daemon.Ticker do
  @moduledoc """
  Ticks every domain on a fixed interval (COS_TICK_INTERVAL_MS). Lease contention is normal.
  """
  use GenServer

  def start_link(interval), do: GenServer.start_link(__MODULE__, interval)

  @impl true
  def init(interval) do
    schedule(interval)
    {:ok, interval}
  end

  @impl true
  def handle_info(:tick, interval) do
    try do
      Cos.Tick.run([])
    rescue
      e -> IO.puts(:stderr, "cos: tick failed: #{Exception.message(e)}")
    end

    schedule(interval)
    {:noreply, interval}
  end

  defp schedule(interval), do: Process.send_after(self(), :tick, interval)
end

defmodule Cos.Boot do
  @moduledoc """
  Starts only what a command needs. A CLI call does not boot Oban, Bandit or Jido: each is started
  by the command that uses it, which keeps the cold start short (see NOTES.md).
  """

  @doc "The base every command needs: the SQLite adapter and the supervisor that owns the repos."
  def base! do
    {:ok, _} = Application.ensure_all_started(:ecto_sqlite3)

    case Process.whereis(Cos.Supervisor) do
      nil -> {:ok, _} = Supervisor.start_link([], strategy: :one_for_one, name: Cos.Supervisor)
      _pid -> :ok
    end

    :ok
  end

  @doc "Start the named applications (for the daemon and the agent step)."
  def apps!(names) do
    {:ok, _} = Application.ensure_all_started(names)
    :ok
  end
end

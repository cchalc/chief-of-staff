defmodule Cos.Workers.Tick do
  @moduledoc "The cron job: one tick for one domain. A held lease is not a failure."
  use Oban.Worker, queue: :tick, max_attempts: 1

  alias Cos.Error

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"domain" => domain}}) do
    case Cos.Tick.run(domain: domain) do
      {:ok, _} -> :ok
      {:error, %Error{code: code}} when code in [:lease_held, :denied] -> :ok
      {:error, %Error{message: message}} -> {:error, message}
    end
  end
end

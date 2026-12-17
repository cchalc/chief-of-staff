defmodule Cos.Repo do
  @moduledoc "The event store, $COS_HOME/cos.db (schemas/store.sql). Started at runtime."
  use Ecto.Repo, otp_app: :cos, adapter: Ecto.Adapters.SQLite3
end

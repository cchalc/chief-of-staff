defmodule Cos.ObanRepo do
  @moduledoc """
  Oban's own tables, in $COS_HOME/oban.db, kept apart so cos.db stays store.sql unchanged.
  """
  use Ecto.Repo, otp_app: :cos, adapter: Ecto.Adapters.SQLite3
end

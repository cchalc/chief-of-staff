defmodule Cos.ObanMigration do
  @moduledoc "Creates Oban's SQLite tables in oban.db (Oban.Migration handles the SQL)."
  use Ecto.Migration

  def up, do: Oban.Migration.up()
  def down, do: Oban.Migration.down()
end

defmodule Cos.MixProject do
  use Mix.Project

  def project do
    [
      app: :cos,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      releases: releases()
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      # Store: Ecto over SQLite (ADR-0003 spike; see NOTES.md for why raw SQL is used on top)
      {:ecto_sql, "~> 3.12"},
      {:ecto_sqlite3, "~> 0.22"},
      # Background ticks: Oban with the SQLite (Lite) engine and its cron plugin
      {:oban, "~> 2.24"},
      # Agent station step only (stable 2.x line; 3.x is beta)
      {:jido, "~> 2.4"},
      # REST
      {:bandit, "~> 1.6"},
      {:plug, "~> 1.16"},
      # Packs and payloads
      {:yaml_elixir, "~> 2.11"},
      {:ex_json_schema, "~> 0.11"},
      {:jason, "~> 1.4"}
    ]
  end

  defp releases do
    [
      cos: [
        include_executables_for: [:unix]
      ]
    ]
  end
end

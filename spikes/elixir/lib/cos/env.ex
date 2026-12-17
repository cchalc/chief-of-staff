defmodule Cos.Env do
  @moduledoc "Settings from the environment, read at call time (docs/cli-contract.md#environment)."

  def home do
    case non_empty("COS_HOME") do
      nil -> Path.join([System.user_home!(), ".local", "state", "chief-of-staff"])
      dir -> Path.expand(dir)
    end
  end

  def domain_paths do
    (non_empty("COS_DOMAIN_PATHS") || "./domains")
    |> String.split(":", trim: true)
    |> Enum.map(&Path.expand/1)
  end

  def model_provider, do: non_empty("COS_MODEL_PROVIDER") || "fake"
  def fake_delay_ms, do: int("COS_FAKE_DELAY_MS", 0)
  def fake_fail?, do: System.get_env("COS_FAKE_FAIL") == "1"
  def lease_ttl_ms, do: int("COS_LEASE_TTL_S", 30) * 1000
  def port, do: int("COS_PORT", 7717)

  def tick_interval_ms do
    case non_empty("COS_TICK_INTERVAL_MS") do
      nil -> nil
      text -> String.to_integer(text)
    end
  end

  def agent?, do: non_empty("COS_AGENT") != nil

  defp non_empty(name) do
    case System.get_env(name) do
      nil -> nil
      "" -> nil
      value -> value
    end
  end

  defp int(name, default) do
    case non_empty(name) do
      nil -> default
      text -> String.to_integer(text)
    end
  end
end

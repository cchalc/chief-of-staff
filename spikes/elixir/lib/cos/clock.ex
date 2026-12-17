defmodule Cos.Clock do
  @moduledoc false

  def now_ms, do: System.system_time(:millisecond)

  @doc "RFC 3339 UTC with milliseconds, e.g. 2026-12-16T09:00:00.000Z."
  def iso(ms) do
    dt = DateTime.from_unix!(ms, :millisecond)
    millis = ms |> rem(1000) |> Integer.to_string() |> String.pad_leading(3, "0")
    Calendar.strftime(dt, "%Y-%m-%dT%H:%M:%S") <> "." <> millis <> "Z"
  end
end

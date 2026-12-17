defmodule Cos.Core.Hash do
  @moduledoc """
  The event hash from docs/cli-contract.md#hash-chain. Pure: the caller supplies the stored
  payload text exactly as it is stored, because that text is what gets hashed.
  """

  @spec event_hash(map()) :: String.t()
  def event_hash(e) do
    [
      e.prev_hash || "",
      e.stream,
      e.item_id || "",
      e.domain || "",
      e.type,
      e.station || "",
      attempt_text(e.attempt),
      e.payload_raw,
      e.actor,
      e.at
    ]
    |> Enum.join("\n")
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp attempt_text(nil), do: ""
  defp attempt_text(n) when is_integer(n), do: Integer.to_string(n)
end

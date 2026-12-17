defmodule Cos.Core.Template do
  @moduledoc """
  Prompt templates (docs/cli-contract.md#item-lifecycle). `{{payload.<field>}}` and
  `{{outputs.<station>}}` are substituted; any other `{{...}}` is a pack error. Pure.
  """

  @token ~r/\{\{\s*([^{}]*?)\s*\}\}/
  @payload ~r/^payload\.([a-z][a-z0-9_]*)$/
  @output ~r/^outputs\.([a-z][a-z0-9_]*)$/

  @doc """
  Check every token at pack load: payload fields must be intake properties, and output stations
  must be ancestors of the station (so their output exists when it runs).
  """
  @spec check(String.t(), [String.t()], [String.t()]) :: :ok | {:error, String.t()}
  def check(template, fields, ancestors) do
    Regex.scan(@token, template, capture: :all_but_first)
    |> Enum.map(fn [token] -> token end)
    |> Enum.find_value(:ok, fn token ->
      cond do
        match = Regex.run(@payload, token) ->
          if Enum.at(match, 1) in fields,
            do: nil,
            else: {:error, "template field #{token} is not in the intake schema"}

        match = Regex.run(@output, token) ->
          if Enum.at(match, 1) in ancestors,
            do: nil,
            else: {:error, "template output #{token} is not an upstream station"}

        true ->
          {:error, "unknown template token {{#{token}}}"}
      end
    end)
    |> case do
      :ok -> :ok
      err -> err
    end
  end

  @doc "Render a template with the item's payload and station outputs. Pure."
  @spec render(String.t(), map(), %{optional(String.t()) => term()}) :: String.t()
  def render(template, payload, outputs) do
    Regex.replace(@token, template, fn _whole, token ->
      cond do
        match = Regex.run(@payload, token) -> to_text(Map.get(payload, Enum.at(match, 1)))
        match = Regex.run(@output, token) -> to_text(Map.get(outputs, Enum.at(match, 1)))
        true -> ""
      end
    end)
  end

  defp to_text(nil), do: ""
  defp to_text(v) when is_binary(v), do: v
  defp to_text(v), do: Jason.encode!(v)
end

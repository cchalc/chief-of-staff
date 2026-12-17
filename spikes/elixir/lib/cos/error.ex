defmodule Cos.Error do
  @moduledoc """
  A contract error: a code from docs/cli-contract.md (exit codes table) and one sentence.
  """

  @exit_codes %{
    internal: 1,
    usage: 2,
    not_found: 3,
    denied: 4,
    lease_held: 5,
    refused: 6,
    invalid: 7,
    integrity: 8
  }

  @enforce_keys [:code, :message]
  defstruct [:code, :message]

  @type code ::
          :internal
          | :usage
          | :not_found
          | :denied
          | :lease_held
          | :refused
          | :invalid
          | :integrity
  @type t :: %__MODULE__{code: code(), message: String.t()}

  @spec new(code(), String.t()) :: t()
  def new(code, message) when is_map_key(@exit_codes, code),
    do: %__MODULE__{code: code, message: message}

  @spec exit_code(t()) :: non_neg_integer()
  def exit_code(%__MODULE__{code: code}), do: Map.fetch!(@exit_codes, code)

  @spec to_json(t()) :: map()
  def to_json(%__MODULE__{code: code, message: message}) do
    %{"error" => %{"code" => Atom.to_string(code), "message" => message}}
  end
end

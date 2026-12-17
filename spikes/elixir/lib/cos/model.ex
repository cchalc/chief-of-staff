defmodule Cos.Model do
  @moduledoc """
  The ModelProvider port (ADR-0002, decision 8). Agent stations call `complete/1`; the provider is
  chosen by COS_MODEL_PROVIDER. Only `fake` exists in this spike.
  """

  @callback complete(prompt :: String.t()) ::
              {:ok, %{text: String.t(), spend_usd: number()}} | {:error, String.t()}

  def complete(prompt) do
    case Cos.Env.model_provider() do
      "fake" -> Cos.Model.Fake.complete(prompt)
      other -> {:error, "no model provider named #{inspect(other)}"}
    end
  end
end

defmodule Cos.Model.Fake do
  @moduledoc """
  Offline, deterministic provider: echoes the prompt. Honours COS_FAKE_DELAY_MS and
  COS_FAKE_FAIL.
  """
  @behaviour Cos.Model

  @impl true
  def complete(prompt) do
    case Cos.Env.fake_delay_ms() do
      0 -> :ok
      ms -> Process.sleep(ms)
    end

    if Cos.Env.fake_fail?(),
      do: {:error, "fake provider failure (COS_FAKE_FAIL=1)"},
      else: {:ok, %{text: "[fake] " <> prompt, spend_usd: 0}}
  end
end

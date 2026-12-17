defmodule Cos.Agent.ModelAction do
  @moduledoc """
  The agent-station step, as a Jido 2.x action (Jido.Action). It wraps the ModelProvider port and
  nothing else: the rest of the runtime does not depend on Jido.
  """

  use Jido.Action,
    name: "cos_model_complete",
    description: "Complete a prompt with the configured ModelProvider",
    schema: [prompt: [type: :string, required: true]]

  @impl true
  def run(%{prompt: prompt}, _context), do: Cos.Model.complete(prompt)
end

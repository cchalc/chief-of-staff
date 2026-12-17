defmodule Cos.MCP do
  @moduledoc """
  The MCP server (docs/cli-contract.md#cos-mcp): JSON-RPC 2.0 over stdio, one message per line,
  hand-rolled (no library; see NOTES.md). Exits when stdin closes. Only the six contract tools;
  none of them answers a gate, turns a kill off, or relaxes a mode.
  """

  alias Cos.{Error, Ops}

  @protocol "2025-06-18"
  @object %{"type" => "object", "additionalProperties" => false}

  defp tools do
    [
      %{
        name: "cos_domains",
        description: "List the loaded domain packs.",
        inputSchema: Map.put(@object, "properties", %{}),
        call: fn _ -> Ops.domains() end
      },
      %{
        name: "cos_intake",
        description:
          "Create an item in a domain from a payload that matches the pack's intake schema.",
        inputSchema:
          Map.merge(@object, %{
            "properties" => %{
              "domain" => %{"type" => "string"},
              "payload" => %{"type" => "object"}
            },
            "required" => ["domain", "payload"]
          }),
        call: fn args -> Ops.intake(args["domain"], args["payload"]) end
      },
      %{
        name: "cos_status",
        description:
          "Status of one item, or of every item (newest first) when item_id is omitted.",
        inputSchema: Map.put(@object, "properties", %{"item_id" => %{"type" => "string"}}),
        call: fn args -> if id = args["item_id"], do: Ops.status(id), else: Ops.status_all() end
      },
      %{
        name: "cos_events",
        description: "The event history of one item.",
        inputSchema:
          Map.merge(@object, %{
            "properties" => %{"item_id" => %{"type" => "string"}},
            "required" => ["item_id"]
          }),
        call: fn args -> Ops.events(args["item_id"]) end
      },
      %{
        name: "cos_gate_list",
        description: "Open gates: the ask, the shown outputs and the approvers. Read-only.",
        inputSchema: Map.put(@object, "properties", %{"domain" => %{"type" => "string"}}),
        call: fn args -> Ops.gate_list(args["domain"]) end
      },
      %{
        name: "cos_kill_on",
        description:
          "Stop the factory (global, or a scope). Recorded as agent:mcp. " <>
            "Turning a kill off is not offered.",
        inputSchema: Map.put(@object, "properties", %{"scope" => %{"type" => "string"}}),
        call: fn args -> Ops.set_control("kill", "on", args["scope"] || "global", "agent:mcp") end
      }
    ]
  end

  @doc "Serve until stdin closes."
  def serve do
    loop()
  end

  defp loop do
    case IO.read(:stdio, :line) do
      :eof ->
        :ok

      {:error, _} ->
        :ok

      line ->
        case handle(String.trim(line)) do
          nil -> :ok
          response -> IO.write(Jason.encode!(response) <> "\n")
        end

        loop()
    end
  end

  defp handle(""), do: nil

  defp handle(line) do
    case Jason.decode(line) do
      {:ok, %{"method" => method} = msg} ->
        dispatch(
          method,
          Map.get(msg, "id"),
          Map.get(msg, "params") || %{},
          Map.has_key?(msg, "id")
        )

      {:ok, _} ->
        rpc_error(nil, -32_600, "invalid request")

      {:error, _} ->
        rpc_error(nil, -32_700, "parse error")
    end
  end

  defp dispatch("initialize", id, _params, _has_id) do
    result(id, %{
      "protocolVersion" => @protocol,
      "capabilities" => %{"tools" => %{"listChanged" => false}},
      "serverInfo" => %{"name" => "cos", "version" => "0.1.0"}
    })
  end

  defp dispatch("notifications/" <> _, _id, _params, false), do: nil
  defp dispatch("ping", id, _params, _), do: result(id, %{})

  defp dispatch("tools/list", id, _params, _) do
    result(id, %{"tools" => Enum.map(tools(), &Map.take(&1, [:name, :description, :inputSchema]))})
  end

  defp dispatch("tools/call", id, params, _) do
    name = params["name"]
    args = params["arguments"] || %{}

    case Enum.find(tools(), &(&1.name == name)) do
      nil -> rpc_error(id, -32_602, "unknown tool #{inspect(name)}")
      tool -> result(id, tool_result(tool.call.(args)))
    end
  end

  defp dispatch(_method, nil, _params, false), do: nil
  defp dispatch(method, id, _params, _), do: rpc_error(id, -32_601, "method not found: #{method}")

  defp tool_result({:ok, body}), do: %{"content" => [text(body)], "isError" => false}

  defp tool_result({:error, %Error{} = err}),
    do: %{"content" => [text(Error.to_json(err))], "isError" => true}

  defp text(body), do: %{"type" => "text", "text" => Jason.encode!(body)}

  defp result(id, body), do: %{"jsonrpc" => "2.0", "id" => id, "result" => body}

  defp rpc_error(id, code, message) do
    %{"jsonrpc" => "2.0", "id" => id, "error" => %{"code" => code, "message" => message}}
  end
end

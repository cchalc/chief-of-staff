defmodule Cos.REST do
  @moduledoc """
  REST on 127.0.0.1 (docs/cli-contract.md#cos-daemon). It maps onto Cos.Ops and never answers a
  gate or changes a control: those routes do not exist, so they return 404.
  """

  use Plug.Router

  alias Cos.{Error, Ops}

  plug(Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: Jason)
  plug(:match)
  plug(:dispatch)

  get "/v1/health" do
    send_json(conn, 200, %{"ok" => true})
  end

  get "/v1/items" do
    respond(conn, Ops.status_all(), 200)
  end

  get "/v1/items/:id" do
    respond(conn, Ops.status(id), 200)
  end

  get "/v1/items/:id/events" do
    respond(conn, Ops.events(id), 200)
  end

  get "/v1/gates" do
    respond(conn, Ops.gate_list(), 200)
  end

  post "/v1/items" do
    case conn.body_params do
      %{"domain" => domain, "payload" => payload} when is_binary(domain) ->
        respond(conn, Ops.intake(domain, payload), 201)

      _ ->
        send_json(
          conn,
          400,
          Error.to_json(Error.new(:usage, "body must be {\"domain\": ..., \"payload\": ...}"))
        )
    end
  end

  match _ do
    send_json(conn, 404, Error.to_json(Error.new(:not_found, "no such route")))
  end

  defp respond(conn, {:ok, body}, status), do: send_json(conn, status, body)

  defp respond(conn, {:error, %Error{} = err}, _status) do
    send_json(conn, http_status(err.code), Error.to_json(err))
  end

  defp http_status(:not_found), do: 404
  defp http_status(:usage), do: 400
  defp http_status(:invalid), do: 422
  defp http_status(code) when code in [:denied, :refused], do: 403
  defp http_status(:lease_held), do: 409
  defp http_status(_), do: 500

  defp send_json(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(status, Jason.encode!(body))
  end
end

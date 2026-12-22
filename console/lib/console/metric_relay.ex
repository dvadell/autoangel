defmodule Console.MetricRelay do
  @moduledoc """
  `POST /api/v1/metric`: passes an Angelweb probe to the Engine's ingest port, so
  only the Console has to be reachable from outside.

  The Console does not log the probe in or read it. It sends the body and the
  probe's own `Authorization` header to `AUTOANGEL_CONSOLE_INGEST_URL` and returns
  the Engine's status and body. The Engine decides: it needs the ingest token
  unless `AUTOANGEL_LEGACY_METRIC_ANONYMOUS=true`.

  With no ingest URL the route answers 404, as if it did not exist. An Engine
  that cannot be reached gives 502.
  """
  use Phoenix.Controller, formats: [:json]

  import Plug.Conn

  @max_body 1_048_576
  @timeout 5_000
  @path "/api/v1/metric"

  def create(conn, _params) do
    case Application.get_env(:autoangel_console, :ingest_url) do
      nil -> send_resp(conn, 404, "not found")
      base -> relay(conn, String.trim_trailing(base, "/") <> @path)
    end
  end

  defp relay(conn, url) do
    case read_body(conn, length: @max_body) do
      {:ok, body, conn} -> forward(conn, url, body)
      {:more, _partial, conn} -> send_resp(conn, 413, "request body too large")
      {:error, _reason} -> send_resp(conn, 400, "bad request")
    end
  end

  defp forward(conn, url, body) do
    headers =
      for value <- get_req_header(conn, "authorization"),
          do: {~c"authorization", String.to_charlist(value)}

    request = {String.to_charlist(url), headers, ~c"application/json", body}
    options = [timeout: @timeout, connect_timeout: @timeout]

    case :httpc.request(:post, request, options, body_format: :binary) do
      {:ok, {{_version, status, _text}, resp_headers, resp_body}} ->
        conn
        |> put_resp_content_type(content_type(resp_headers), nil)
        |> send_resp(status, resp_body)

      {:error, _reason} ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(502, ~s({"error":"the Engine could not be reached"}))
    end
  end

  defp content_type(headers) do
    Enum.find_value(headers, "text/plain", fn {name, value} ->
      if :string.lowercase(name) == ~c"content-type", do: List.to_string(value)
    end)
  end
end

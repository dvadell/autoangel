defmodule Console.OriginTest do
  @moduledoc "The LiveView socket origin check, as Phoenix runs it, behind a TLS proxy."
  use ExUnit.Case, async: true

  @moduletag :capture_log

  import Plug.Test

  alias Phoenix.Socket.Transport

  # The proxy speaks plain http to the Console on its own port.
  defp proxied(origin) do
    conn(:get, "http://127.0.0.1:4020/live/websocket")
    |> Plug.Conn.put_req_header("origin", origin)
  end

  defp check(origins, origin) do
    opts = [check_origin: Console.Application.check_origin(origins)]
    handler = {__MODULE__, make_ref()}
    conn = Transport.check_origin(proxied(origin), handler, Console.Endpoint, opts, & &1)
    if conn.halted, do: :refused, else: :accepted
  end

  # False positive: exercises Console.Application.check_origin via the check/2 helper.
  # credo:disable-for-next-line Jump.CredoChecks.VacuousTest
  test "with no list, the public https origin is refused behind the proxy" do
    assert check([], "https://angel.example.com") == :refused
  end

  # False positive: exercises Console.Application.check_origin via the check/2 helper.
  # credo:disable-for-next-line Jump.CredoChecks.VacuousTest
  test "a listed origin is accepted and others stay refused" do
    assert check(["https://angel.example.com"], "https://angel.example.com") == :accepted
    assert check(["https://angel.example.com"], "https://evil.example") == :refused
    assert check(["https://angel.example.com"], "http://angel.example.com") == :refused
  end
end

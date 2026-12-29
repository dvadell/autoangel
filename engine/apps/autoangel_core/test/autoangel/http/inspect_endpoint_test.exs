defmodule Autoangel.HTTP.InspectEndpointTest do
  @moduledoc "`POST /api/v1/evaluate` and `POST /api/v1/series/detail`."
  use ExUnit.Case, async: true

  import Plug.Conn

  alias Autoangel.HTTP.Control

  # Test-only fixture token, not a real credential.
  # credo:disable-for-next-line OeditusCredo.Check.Security.HardcodedCredentials
  @token "control-token"
  @config %{control_api: %{token: @token}}
  @series %{"name" => "wave", "labels" => %{"job" => "test"}}

  setup_all do
    Application.put_env(:plug, :validate_header_keys_during_test, false)
    :ok
  end

  defp post(path, body, opts \\ []) do
    test_pid = self()

    inspect_fun = fn key, call ->
      send(test_pid, {:inspect, key, call})
      Keyword.get(opts, :answer, {:ok, %{"anomalous" => true}})
    end

    conn =
      Plug.Test.conn(:post, path, if(is_binary(body), do: body, else: JSON.encode!(body)))
      |> put_req_header("authorization", "Bearer " <> Keyword.get(opts, :token, @token))
      |> put_req_header("content-type", "application/json")
      |> Control.call(
        config: @config,
        inspect_fun: inspect_fun,
        ready_fun: fn -> Keyword.get(opts, :ready, true) end
      )

    {conn.status, if(conn.resp_body not in ["", "unauthorized"], do: JSON.decode!(conn.resp_body))}
  end

  test "evaluate scores a value for the named Series" do
    assert {200, %{"series" => @series, "evaluation" => %{"anomalous" => true}}} =
             post("/api/v1/evaluate", %{"series" => @series, "value" => 2, "timestamp" => 1000})

    assert_received {:inspect, {"wave", [{"job", "test"}]}, {:evaluate, 1000, 2}}
  end

  test "the timestamp is optional" do
    assert {200, _} = post("/api/v1/evaluate", %{"series" => @series, "value" => 1.5})
    assert_received {:inspect, _key, {:evaluate, nil, 1.5}}
  end

  test "detail merges the Series name and labels with the description" do
    assert {200, %{"series" => %{"name" => "wave", "status" => "healthy"}}} =
             post("/api/v1/series/detail", %{"series" => @series},
               answer: {:ok, %{"status" => "healthy"}}
             )
  end

  test "invalid requests name the field and reach no Worker" do
    assert {400, %{"field" => "value"}} =
             post("/api/v1/evaluate", %{"series" => @series, "value" => "2"})

    assert {400, %{"field" => "timestamp"}} =
             post("/api/v1/evaluate", %{"series" => @series, "value" => 2, "timestamp" => "now"})

    assert {400, %{"field" => "series"}} = post("/api/v1/evaluate", %{"value" => 2})

    assert {400, %{"field" => "series"}} =
             post("/api/v1/series/detail", %{"series" => %{"name" => "x", "labels" => %{"a" => 1}}})

    assert {400, %{"field" => "body"}} = post("/api/v1/series/detail", "not json")
    refute_received {:inspect, _, _}
  end

  test "an unknown Series is 404 and a starting Engine is 503" do
    assert {404, %{"error" => "not_found"}} =
             post("/api/v1/series/detail", %{"series" => @series}, answer: {:error, :not_found})

    assert {503, _} = post("/api/v1/evaluate", %{"series" => @series, "value" => 1}, ready: false)
  end

  test "the Control_API credential is required" do
    assert {401, nil} =
             post("/api/v1/evaluate", %{"series" => @series, "value" => 1}, token: "wrong")
  end
end

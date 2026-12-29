defmodule Autoangel.HTTP.GraphUpdateTest do
  @moduledoc "`POST /api/v1/graph`: the Console edits a graph's title and notes."
  use ExUnit.Case, async: true

  import Plug.Conn

  alias Autoangel.HTTP.Control

  # Test-only fixture token, not a real credential.
  # credo:disable-for-next-line OeditusCredo.Check.Security.HardcodedCredentials
  @token "control-token"
  @config %{control_api: %{token: @token}}

  setup_all do
    Application.put_env(:plug, :validate_header_keys_during_test, false)
    :ok
  end

  defp post(body, opts \\ []) do
    conn =
      Plug.Test.conn(
        :post,
        "/api/v1/graph",
        if(is_binary(body), do: body, else: JSON.encode!(body))
      )
      |> put_req_header("authorization", "Bearer " <> Keyword.get(opts, :token, @token))
      |> put_req_header("content-type", "application/json")
      |> Control.call(config: @config, storage_writer: Keyword.get(opts, :writer, self()))

    {conn.status, if(conn.resp_body not in ["", "unauthorized"], do: JSON.decode!(conn.resp_body))}
  end

  test "a title and notes go to the Storage_Writer as graph data" do
    assert {202, %{"accepted" => true}} =
             post(%{"name" => "queue_depth", "title" => "Queue", "notes" => "Watch it"})

    assert_received {:"$gen_cast",
                     {:enqueue, :graph_meta,
                      [%{name: "queue_depth", title: "Queue", notes: "Watch it"}]}}
  end

  test "only the given field is sent, so the other keeps its stored value" do
    assert {202, _} = post(%{"name" => "q", "notes" => ""})
    assert_received {:"$gen_cast", {:enqueue, :graph_meta, [row]}}
    assert row == %{name: "q", notes: ""}
  end

  test "a missing name, a long title or neither title nor notes is a 400" do
    assert {400, %{"field" => "name"}} = post(%{"title" => "x"})
    assert {400, %{"field" => "name"}} = post(%{"name" => "  ", "title" => "x"})

    assert {400, %{"field" => "title"}} =
             post(%{"name" => "q", "title" => String.duplicate("x", 201)})

    assert {400, %{"field" => "title"}} = post(%{"name" => "q"})
    assert {400, %{"field" => "body"}} = post("[1]")
    refute_received {:"$gen_cast", _}
  end

  test "a wrong token is refused" do
    assert {401, _} = post(%{"name" => "q", "title" => "x"}, token: "nope")
    refute_received {:"$gen_cast", _}
  end

  test "with no Storage_Writer there is nowhere to keep it" do
    assert {503, %{"error" => "no storage"}} =
             post(%{"name" => "q", "title" => "x"}, writer: :no_such_writer_process)
  end
end

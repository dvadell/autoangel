defmodule AutoangelTsdb.GraphMetaTest do
  @moduledoc """
  Graph data and graph events against real TimescaleDB (127.0.0.1, port from
  AUTOANGEL_TEST_DB_PORT, default 5433), skipping when it is unreachable. Each
  test runs in its own schema.
  """
  use ExUnit.Case, async: false

  @moduletag :integration

  @port String.to_integer(System.get_env("AUTOANGEL_TEST_DB_PORT", "5433"))
  @conn_opts [
    hostname: "127.0.0.1",
    port: @port,
    username: "autoangel",
    password: "autoangel",
    database: "autoangel",
    connect_timeout: 2_000,
    timeout: 5_000
  ]

  setup do
    with true <- reachable?(),
         {:ok, conn} <- Postgrex.start_link(@conn_opts) do
      schema = "aa_gm_#{System.system_time(:microsecond)}_#{:erlang.phash2(make_ref())}"
      {:ok, _} = Postgrex.query(conn, "CREATE SCHEMA #{schema}", [])
      {:ok, _} = Postgrex.query(conn, "SET search_path TO #{schema}, public", [])
      {:ok, 4} = AutoangelTsdb.migrate(conn)

      on_exit(fn ->
        with {:ok, c} <- Postgrex.start_link(@conn_opts) do
          _ = Postgrex.query(c, "DROP SCHEMA IF EXISTS #{schema} CASCADE", [])
          GenServer.stop(c)
        end
      end)

      {:ok, conn: conn}
    else
      _ -> {:ok, skip: true}
    end
  end

  defp reachable? do
    case :gen_tcp.connect(~c"127.0.0.1", @port, [], 1_000) do
      {:ok, socket} -> :gen_tcp.close(socket) == :ok
      _ -> false
    end
  end

  defp skip_or(%{skip: true}, _fun), do: IO.puts("[integration] skipped: TimescaleDB unreachable")
  defp skip_or(%{conn: conn}, fun), do: fun.(conn)

  defp row(conn, name) do
    {:ok, %{rows: rows}} =
      Postgrex.query(
        conn,
        "SELECT title, notes, units, graph_type, min_value, max_value, updated_at FROM graph_meta WHERE name = $1",
        [name]
      )

    rows
  end

  test "a first write creates the row, with empty title and notes", ctx do
    skip_or(ctx, fn conn ->
      assert :ok =
               AutoangelTsdb.write_graph_meta(conn, [
                 %{name: "q", units: "ms", min_value: 0.0, max_value: 5.0}
               ])

      assert [["", "", "ms", nil, +0.0, 5.0, _]] = row(conn, "q")
    end)
  end

  test "a later write that omits a key keeps the stored value", ctx do
    skip_or(ctx, fn conn ->
      :ok = AutoangelTsdb.write_graph_meta(conn, [%{name: "q", units: "ms", max_value: 5.0}])
      :ok = AutoangelTsdb.write_graph_meta(conn, [%{name: "q", title: "Queue time"}])

      assert [["Queue time", "", "ms", nil, nil, 5.0, _]] = row(conn, "q")
    end)
  end

  test "writing the same data again does not touch updated_at", ctx do
    skip_or(ctx, fn conn ->
      meta = %{name: "q", units: "ms", max_value: 5.0}
      :ok = AutoangelTsdb.write_graph_meta(conn, [meta])
      [[_, _, _, _, _, _, first]] = row(conn, "q")
      Process.sleep(20)
      :ok = AutoangelTsdb.write_graph_meta(conn, [meta])
      assert [[_, _, _, _, _, _, ^first]] = row(conn, "q")
    end)
  end

  test "one batch with the same name twice becomes one write, later keys winning", ctx do
    skip_or(ctx, fn conn ->
      assert :ok =
               AutoangelTsdb.write_graph_meta(conn, [
                 %{name: "q", units: "s", min_value: 1.0},
                 %{name: "q", units: "ms"},
                 %{name: "r", units: "b"}
               ])

      assert [["", "", "ms", nil, 1.0, nil, _]] = row(conn, "q")
      assert [["", "", "b", nil, nil, nil, _]] = row(conn, "r")
    end)
  end

  test "graph events are stored with their time", ctx do
    skip_or(ctx, fn conn ->
      assert :ok =
               AutoangelTsdb.write_graph_events(conn, [
                 %{name: "q", text: "Value 9 is above max_value 5.0", ts_ms: 1_700_000_000_000}
               ])

      assert {:ok, %{rows: [["Value 9 is above max_value 5.0", ts]]}} =
               Postgrex.query(conn, "SELECT text, ts FROM graph_events WHERE name = 'q'", [])

      assert DateTime.to_unix(ts, :millisecond) == 1_700_000_000_000
    end)
  end
end

defmodule Console.MetricRelayTest do
  @moduledoc "The `POST /api/v1/metric` relay against a fake Engine ingest port."
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test

  defmodule FakeIngest do
    @moduledoc false
    import Plug.Conn

    def init(opts), do: opts

    def call(%Plug.Conn{method: "POST", request_path: "/api/v1/metric"} = conn, _opts) do
      {:ok, body, conn} = read_body(conn)

      case get_req_header(conn, "authorization") do
        ["Bearer good"] ->
          send(:relay_test, {:engine_got, body})

          conn
          |> put_resp_content_type("application/json")
          |> send_resp(201, ~s({"message":"Data sent to TimescaleDB"}))

        _ ->
          send_resp(conn, 401, "unauthorized")
      end
    end

    def call(conn, _opts), do: send_resp(conn, 404, "not found")
  end

  @probe ~s({"short_name":"test","graph_value":1,"type":"g"})

  setup do
    Process.register(self(), :relay_test)
    previous = Map.new([:ingest_url, :auth], &{&1, Application.get_env(:autoangel_console, &1)})

    on_exit(fn ->
      for {key, value} <- previous, do: Application.put_env(:autoangel_console, key, value)
    end)

    server =
      start_supervised!({Bandit, plug: FakeIngest, ip: {127, 0, 0, 1}, port: 0, startup_log: false})

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    Application.put_env(:autoangel_console, :ingest_url, "http://127.0.0.1:#{port}/")
    %{port: port}
  end

  defp post_probe(headers) do
    Enum.reduce(headers, conn(:post, "/api/v1/metric", @probe), fn {k, v}, c ->
      put_req_header(c, k, v)
    end)
    |> put_req_header("content-type", "application/json")
    |> Console.Router.call([])
  end

  test "a probe with the right token reaches the Engine and gets its reply" do
    conn = post_probe([{"authorization", "Bearer good"}])

    assert conn.status == 201
    assert conn.resp_body == ~s({"message":"Data sent to TimescaleDB"})
    assert [content_type] = get_resp_header(conn, "content-type")
    assert content_type =~ "application/json"
    assert_received {:engine_got, @probe}
  end

  test "the Console needs no login: the Engine's refusal comes back as is" do
    conn = post_probe([])

    assert conn.status == 401
    assert conn.resp_body == "unauthorized"
    refute_received {:engine_got, _}
  end

  test "the Console's own credentials are not what opens the route" do
    Application.put_env(:autoangel_console, :auth, [{:basic, "ops", "pw"}])
    conn = post_probe([{"authorization", "Basic " <> Base.encode64("ops:pw")}])

    assert conn.status == 401
  end

  test "with no ingest URL the route does not exist" do
    Application.put_env(:autoangel_console, :ingest_url, nil)

    assert post_probe([{"authorization", "Bearer good"}]).status == 404
  end

  test "an Engine that is down gives 502" do
    {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, free} = :inet.port(socket)
    :gen_tcp.close(socket)
    Application.put_env(:autoangel_console, :ingest_url, "http://127.0.0.1:#{free}")

    conn = post_probe([{"authorization", "Bearer good"}])

    assert conn.status == 502
    assert conn.resp_body =~ "could not be reached"
  end

  test "a body over 1 MiB gets 413 and is not sent" do
    big = String.duplicate("x", 1_048_577)

    conn =
      conn(:post, "/api/v1/metric", big)
      |> put_req_header("authorization", "Bearer good")
      |> Console.Router.call([])

    assert conn.status == 413
    refute_received {:engine_got, _}
  end
end

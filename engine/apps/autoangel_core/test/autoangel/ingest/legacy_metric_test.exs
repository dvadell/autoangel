defmodule Autoangel.Ingest.LegacyMetricTest do
  @moduledoc """
  `POST /api/v1/metric`, the Angelweb probe format. The rules and the messages
  come from Angelweb's `IncomingMetricPayload` and `MetricController`.
  """
  use ExUnit.Case, async: false

  import Plug.Conn

  alias Autoangel.Exposition.Sample
  alias Autoangel.HTTP.Ingest, as: HTTPIngest
  alias Autoangel.Ingest.LegacyMetric
  alias Autoangel.SeriesRegistry

  describe "parse/1" do
    test "Angelweb's README example becomes a gauge Sample" do
      body = ~S({"short_name":"example_metric","graph_value":43,"reporter":"dummy_reporter"})

      assert {:ok, %Sample{} = sample, %{name: "example_metric"}} = LegacyMetric.parse(body)
      assert sample.name == "example_metric"
      assert sample.value == 43.0
      assert sample.labels == %{"reporter" => "dummy_reporter"}
      assert sample.type_hint == :gauge
      assert sample.timestamp == nil
    end

    test "type c is a counter, type g and no type are gauges" do
      assert {:ok, %Sample{type_hint: :counter}, _meta} =
               LegacyMetric.parse(~S({"short_name":"m","graph_value":1,"type":"c"}))

      assert {:ok, %Sample{type_hint: :gauge}, _meta} =
               LegacyMetric.parse(~S({"short_name":"m","graph_value":1,"type":"g"}))

      assert {:ok, %Sample{type_hint: :gauge}, _meta} =
               LegacyMetric.parse(~S({"short_name":"m","graph_value":1}))
    end

    test "decimals and numeric strings are accepted" do
      assert {:ok, %Sample{value: 4.5}, _meta} =
               LegacyMetric.parse(~S({"short_name":"m","graph_value":4.5}))

      assert {:ok, %Sample{value: 7.0}, _meta} =
               LegacyMetric.parse(~S({"short_name":"m","graph_value":"7"}))

      assert {:ok, %Sample{value: 7.25}, _meta} =
               LegacyMetric.parse(~S({"short_name":"m","graph_value":"7.25"}))
    end

    test "a name Autoangel cannot hold is made safe" do
      assert {:ok, %Sample{name: "backuptimes"}, _meta} =
               LegacyMetric.parse(~S({"short_name":"backup time-s","graph_value":1}))

      assert {:ok, %Sample{name: "_9lives"}, _meta} =
               LegacyMetric.parse(~S({"short_name":"9lives","graph_value":1}))
    end

    test "the graph's own data comes back as meta, only what was given" do
      body =
        ~S({"short_name":"m","graph_value":1,"units":"s","message":"hi","min_value":0,"max_value":"9.5","graph_type":"time"})

      assert {:ok, %Sample{labels: %{}}, meta} = LegacyMetric.parse(body)
      assert meta == %{name: "m", units: "s", graph_type: "time", min_value: 0.0, max_value: 9.5}

      assert {:ok, _sample, %{name: "m"} = bare} =
               LegacyMetric.parse(~S({"short_name":"m","graph_value":1}))

      assert map_size(bare) == 1
    end

    test "a limit that is not a number is refused" do
      assert {:error, %{"min_value" => ["is invalid"]}} =
               LegacyMetric.parse(~S({"short_name":"m","graph_value":1,"min_value":"low"}))
    end

    test "a name with nothing left after cleaning is invalid" do
      assert {:error, %{"short_name" => ["is invalid"]}} =
               LegacyMetric.parse(~S({"short_name":"-- !!","graph_value":1}))
    end

    test "errors use Angelweb's field names and words" do
      assert {:error, %{"short_name" => ["can't be blank"], "graph_value" => ["can't be blank"]}} =
               LegacyMetric.parse("{}")

      assert {:error, %{"type" => ["must be 'g' or 'c'"]}} =
               LegacyMetric.parse(~S({"short_name":"m","graph_value":1,"type":"x"}))

      assert {:error, %{"graph_value" => ["is invalid"]}} =
               LegacyMetric.parse(~S({"short_name":"m","graph_value":"abc"}))

      assert {:error, %{"short_name" => ["is invalid"]}} =
               LegacyMetric.parse(~S({"short_name":5,"graph_value":1}))

      assert {:error, %{"short_name" => ["can't be blank"]}} =
               LegacyMetric.parse(~S({"short_name":"  ","graph_value":1}))
    end

    test "a body that is not a JSON object is refused" do
      assert {:error, :not_a_json_object} = LegacyMetric.parse("[1]")
      assert {:error, :not_a_json_object} = LegacyMetric.parse("nope")
    end
  end

  describe "over HTTP" do
    # Test-only fixture token, not a real credential.
    # credo:disable-for-next-line OeditusCredo.Check.Security.HardcodedCredentials
    @token "legacy-token"

    setup do
      if pid = Process.whereis(SeriesRegistry), do: GenServer.stop(pid)
      {:ok, registry} = SeriesRegistry.start_link(per_metric_limit: 100, total_limit: 1_000)
      Process.unlink(registry)

      on_exit(fn -> if Process.alive?(registry), do: GenServer.stop(registry) end)
      :ok
    end

    defp pipeline(anonymous) do
      HTTPIngest.init(
        role: :ingest,
        config: %{
          ingest: %{token: @token},
          ingest_rate_limit: %{rate: 1_000, burst: 1_000},
          legacy_metric: %{anonymous: anonymous}
        },
        table: String.to_atom("legacy_ingest_#{System.unique_integer([:positive])}"),
        worker_fun: fn _index -> self() end,
        storage_writer: self(),
        receive_time: 5_000
      )
    end

    defp post_metric(body, pipeline, token \\ nil, path \\ "/api/v1/metric") do
      conn = Plug.Test.conn(:post, path, body)
      conn = if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn
      HTTPIngest.call(put_req_header(conn, "content-type", "application/json"), pipeline)
    end

    test "with the switch on, an anonymous post gets Angelweb's 201 reply" do
      conn = post_metric(~S({"short_name":"example_metric","graph_value":43}), pipeline(true))

      assert conn.status == 201
      assert JSON.decode!(conn.resp_body) == %{"message" => "Data sent to TimescaleDB"}
      assert_receive {:"$gen_cast", {:samples, [%Sample{name: "example_metric", value: 43.0}]}}
    end

    test "units and limits go to the Storage_Writer as graph data" do
      body = ~S({"short_name":"q","graph_value":1,"units":"ms","min_value":0,"max_value":5})
      assert post_metric(body, pipeline(true)).status == 201

      assert_receive {:"$gen_cast",
                      {:enqueue, :graph_meta,
                       [%{name: "q", units: "ms", min_value: +0.0, max_value: 5.0}]}}
    end

    test "a value above max_value writes an event with Angelweb's words" do
      body = ~S({"short_name":"range_hi","graph_value":912,"max_value":500})
      assert post_metric(body, pipeline(true)).status == 201

      assert_receive {:"$gen_cast",
                      {:enqueue, :graph_event,
                       [%{name: "range_hi", text: "Value 912 is above max_value 500.0", ts_ms: ts}]}}

      assert is_integer(ts)
    end

    test "a value below min_value writes an event, a decimal value keeps its decimals" do
      body = ~S({"short_name":"range_lo","graph_value":-0.5,"min_value":0})
      assert post_metric(body, pipeline(true)).status == 201

      assert_receive {:"$gen_cast",
                      {:enqueue, :graph_event, [%{text: "Value -0.5 is below min_value 0.0"}]}}
    end

    test "a value on the limit or inside it writes no event" do
      assert post_metric(
               ~S({"short_name":"range_in","graph_value":5,"max_value":5}),
               pipeline(true)
             ).status == 201

      assert post_metric(~S({"short_name":"range_in","graph_value":3}), pipeline(true)).status ==
               201

      refute_receive {:"$gen_cast", {:enqueue, :graph_event, _}}
    end

    test "a later probe without limits is checked against the last ones seen" do
      assert post_metric(
               ~S({"short_name":"range_mem","graph_value":1,"max_value":10}),
               pipeline(true)
             ).status == 201

      assert post_metric(~S({"short_name":"range_mem","graph_value":11}), pipeline(true)).status ==
               201

      assert_receive {:"$gen_cast",
                      {:enqueue, :graph_event, [%{text: "Value 11 is above max_value 10.0"}]}}
    end

    test "a post with no graph data sends none" do
      assert post_metric(~S({"short_name":"q","graph_value":1}), pipeline(true)).status == 201
      refute_receive {:"$gen_cast", {:enqueue, :graph_meta, _}}
    end

    test "a counter post reaches the Workers as a counter" do
      conn = post_metric(~S({"short_name":"hits","graph_value":3,"type":"c"}), pipeline(true))
      assert conn.status == 201
      assert_receive {:"$gen_cast", {:samples, [%Sample{name: "hits", series_kind: :counter}]}}
    end

    test "with the switch off, an anonymous post is refused" do
      conn = post_metric(~S({"short_name":"m","graph_value":1}), pipeline(false))
      assert conn.status == 401
      refute_receive {:"$gen_cast", {:samples, _}}
    end

    test "with the switch off, a post with the token works" do
      conn = post_metric(~S({"short_name":"m","graph_value":1}), pipeline(false), @token)
      assert conn.status == 201
    end

    test "the switch does not open the other endpoints" do
      conn = post_metric("m 1\n", pipeline(true), nil, "/api/v1/push")
      assert conn.status == 401
    end

    test "a bad body gets 400 and Angelweb's error shape" do
      conn = post_metric(~S({"graph_value":"x","type":"z"}), pipeline(true))

      assert conn.status == 400

      assert JSON.decode!(conn.resp_body) == %{
               "error" => %{
                 "graph_value" => ["is invalid"],
                 "short_name" => ["can't be blank"],
                 "type" => ["must be 'g' or 'c'"]
               }
             }

      refute_receive {:"$gen_cast", {:samples, _}}
    end
  end
end

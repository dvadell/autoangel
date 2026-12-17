defmodule Autoangel.ConfigTest do
  use ExUnit.Case, async: false

  alias Autoangel.Config
  alias Autoangel.Secret

  test "loads defaults, environment secrets, and redacts secret values" do
    assert {:ok, config} =
             Config.load("[storage]\nbackend = \"none\"\n", %{
               "AUTOANGEL_INGEST_TOKEN" => "ingest-secret",
               "AUTOANGEL_STORAGE_PASSWORD" => "database-secret"
             })

    assert config.cardinality == %{per_metric: 2_000, total: 50_000}
    assert %Secret{} = config.ingest.token
    assert Secret.unwrap(config.ingest.token) == "ingest-secret"
    assert inspect(config.ingest.token) == "[REDACTED]"
    assert to_string(config.ingest.token) == "[REDACTED]"
    assert inspect(config.storage.password) == "[REDACTED]"
  end

  test "runs with no file: credentials, storage and ports come from the environment" do
    # `none` keeps this test inside autoangel_core, which does not load the database app.
    assert {:ok, config} =
             Config.load("\n", %{
               "AUTOANGEL_INGEST_TOKEN" => "ingest-secret",
               "AUTOANGEL_CONTROL_API_TOKEN" => "control-secret",
               "AUTOANGEL_STORAGE_BACKEND" => "none",
               "AUTOANGEL_STORAGE_CONNECTION" => "ecto://u:p@127.0.0.1:5432/d",
               "AUTOANGEL_HTTP_INGEST_PORT" => "9500",
               "AUTOANGEL_HTTP_CONTROL_PORT" => "9501",
               "AUTOANGEL_LEARNING_DURATION" => "600",
               "AUTOANGEL_LEARNING_CYCLES" => "3",
               "AUTOANGEL_SEASONALITY_INTERVAL" => "60"
             })

    assert config.storage.backend == :none
    assert config.learning == %{duration: 600, cycles: 3}
    assert config.seasonality.interval == 60
    assert config.storage.connection == "ecto://u:p@127.0.0.1:5432/d"
    assert config.http == %{ingest_port: 9500, control_port: 9501}
  end

  test "a database backend with no connection stops the start" do
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert catch_exit(
                 Config.load("\n", %{
                   "AUTOANGEL_INGEST_TOKEN" => "a",
                   "AUTOANGEL_CONTROL_API_TOKEN" => "b",
                   "AUTOANGEL_STORAGE_BACKEND" => "timescaledb"
                 })
               )
      end)

    assert log =~ "storage_connection"
  end

  test "a port that is not a whole number stops the start" do
    ExUnit.CaptureLog.capture_log(fn ->
      assert catch_exit(
               Config.load("\n", %{
                 "AUTOANGEL_INGEST_TOKEN" => "a",
                 "AUTOANGEL_CONTROL_API_TOKEN" => "b",
                 "AUTOANGEL_HTTP_INGEST_PORT" => "abc"
               })
             )
    end)
  end

  test "rejects an invalid scrape target without silently dropping it" do
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert catch_exit(Config.load("[[scrape_targets]]\ninterval = 10\ntimeout = 20\n"))
      end)

    assert log =~ "scrape_targets"
  end

  test "logger filter redacts secrets embedded in formatted messages" do
    event = %{msg: {"token=~s", ["database-secret"]}}

    assert %{msg: {:string, "token=[REDACTED]"}} =
             Autoangel.LoggerSecretFilter.filter(event, ["database-secret"])

    escaped = %{msg: {:string, ~s(token=q\\"uote\\\\x)}}

    assert %{msg: {:string, "token=[REDACTED]"}} =
             Autoangel.LoggerSecretFilter.filter(escaped, [~s(q"uote\\x)])

    assert %{msg: {:string, "[REDACTED]=[REDACTED]"}} =
             Autoangel.LoggerSecretFilter.filter(%{msg: "secret=secret"}, ["secret"])

    _ = Autoangel.LoggerSecretFilter.filter(%{msg: {:string, ["bad ", <<255>>]}}, ["secret"])

    report = %{msg: {:report, %{status: "ok"}}}
    assert Autoangel.LoggerSecretFilter.filter(report, ["secret"]) == report
  end

  test "rejects multiple storage backends" do
    assert_invalid_setting(
      ~S"""
      [storage]
      backend = "none"
      backends = ["timescaledb", "timescaledb"]
      """,
      "storage_backend_selection"
    )
  end

  test "rejects invalid cardinality limits" do
    assert_invalid_setting("[cardinality]\nper_metric = 0\n", "cardinality_per_metric")
    assert_invalid_setting("[cardinality]\ntotal = 0\n", "cardinality_total")
  end

  test "rejects invalid learning duration and cycle count" do
    assert_invalid_setting("[learning]\nduration = 0\n", "learning_duration")
    assert_invalid_setting("[learning]\ncycles = 1\n", "learning_cycles")
  end

  test "rejects invalid missing-data settings" do
    assert_invalid_setting("[missing_data]\nmultiple = 1\n", "missing_data_multiple")
    assert_invalid_setting("[missing_data]\nsweep_interval = 0\n", "sweep_interval")
  end

  test "rejects invalid persistence settings" do
    assert_invalid_setting("[persistence]\nn = 0\n", "persistence_n")
    assert_invalid_setting("[persistence]\nm = 0\n", "persistence_m")
  end

  test "rejects invalid candidate pool settings" do
    assert_invalid_setting("[correlation]\ncandidate_pool_limit = 0\n", "candidate_pool_limit")
    assert_invalid_setting("[alerts]\nmax_candidates = 0\n", "alert_max_candidates")

    assert_invalid_setting(
      "[alerts]\nconsole_base_url = \"javascript:alert(1)\"\n",
      "console_base_url"
    )

    assert_invalid_setting("[alerts]\nconsole_base_url = \"\"\n", "console_base_url")
    assert_invalid_setting("[correlation]\nsupport_threshold = -1\n", "support_threshold")
  end

  test "rejects invalid retention windows" do
    assert_invalid_setting("[retention]\nraw = 0\n", "retention_raw")
    assert_invalid_setting("[retention]\naggregate = 0\n", "retention_aggregate")
    assert_invalid_setting("[retention]\nanomaly = 0\n", "retention_anomaly")
  end

  test "rejects an invalid heartbeat interval" do
    assert_invalid_setting("heartbeat_interval = 0\n", "heartbeat_interval")
  end

  test "rejects invalid ingest rate limits" do
    assert_invalid_setting("[ingest_rate_limit]\nrate = 0\n", "ingest_rate")
    assert_invalid_setting("[ingest_rate_limit]\nburst = 0\n", "ingest_burst")
  end

  test "rejects invalid authentication exemptions" do
    assert_invalid_setting("auth_exemptions = [\"/metrics\"]\n", "auth_exemptions")
  end

  test "rejects invalid credentials" do
    assert_invalid_setting("[ingest]\ntoken = \"\"\n", "ingest_credentials")
  end

  test "rejects credentials shared by ingest and Control API" do
    assert_invalid_setting(
      ~S"""
      [ingest]
      token = "same"
      [control_api]
      token = "same"
      """,
      "distinct_credentials"
    )
  end

  test "detection settings have defaults and are validated" do
    {:ok, config} = Config.load("\n", %{})
    assert config.seasonality == %{threshold: 0.3, interval: 21_600}
    assert config.level_shift == %{min_samples: 10}
    assert config.drift == %{threshold: 3.0, window: 4_096}
    assert config.sensitivity == 1.0
    assert config.series_overrides == []

    assert_invalid_setting("[seasonality]\nthreshold = 0\n", "seasonality_threshold")
    assert_invalid_setting("[seasonality]\nthreshold = 1.5\n", "seasonality_threshold")
    assert_invalid_setting("[level_shift]\nmin_samples = 0\n", "level_shift_min_samples")
    assert_invalid_setting("[level_shift]\nmin_samples = 1.5\n", "level_shift_min_samples")
    assert_invalid_setting("[drift]\nthreshold = -1\n", "drift_threshold")
    assert_invalid_setting("[drift]\nwindow = 0\n", "drift_window")
  end

  test "sensitivity must stay within 0.25 to 4.0" do
    for value <- ["0.24", "4.1", "0", "-1"],
        do: assert_invalid_setting("sensitivity = #{value}\n", "sensitivity")

    for value <- ["0.25", "1", "4.0"],
        do: assert({:ok, _} = Config.load("sensitivity = #{value}\n", %{}))
  end

  test "per-Series overrides are validated" do
    ok = ~S"""
    [[series_overrides]]
    name = "errors_total"
    sensitivity = 2.0
    direction = "high"
    """

    assert {:ok, %{series_overrides: [%{name: "errors_total", sensitivity: 2.0}]}} =
             Config.load(ok, %{})

    for bad <- [
          ~S([[series_overrides]]\nsensitivity = 2.0\n),
          ~S([[series_overrides]]\nname = "x"\nsensitivity = 9\n),
          ~S([[series_overrides]]\nname = "x"\ndirection = "sideways"\n),
          ~S([[series_overrides]]\nname = "x"\nother = 1\n)
        ] do
      assert_invalid_setting(String.replace(bad, "\\n", "\n"), "series_overrides")
    end
  end

  describe "Telegram environment variables" do
    @base_env %{
      "AUTOANGEL_INGEST_TOKEN" => "ingest-secret",
      "AUTOANGEL_CONTROL_API_TOKEN" => "control-secret",
      "AUTOANGEL_STORAGE_BACKEND" => "none"
    }

    test "the token and chat reach the telegram plugin section" do
      env =
        Map.merge(@base_env, %{
          "AUTOANGEL_TELEGRAM_BOT_TOKEN" => "1:abc",
          "AUTOANGEL_TELEGRAM_CHAT_ID" => "-100"
        })

      # The test build has no telegram plugin compiled in, so the section is found but unknown.
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:shutdown, {:invalid_configuration, errors}} = catch_exit(Config.load("\n", env))
        assert "plugins.telegram: unknown plugin" in errors
      end)
    end

    test "without the variables no telegram section exists" do
      assert {:ok, config} = Config.load("\n", @base_env)
      refute Map.has_key?(config.plugins, :telegram)
    end

    test "a bad feedback flag is refused" do
      env = Map.put(@base_env, "AUTOANGEL_TELEGRAM_FEEDBACK_BUTTONS", "maybe")

      ExUnit.CaptureLog.capture_log(fn ->
        assert {:shutdown, {:invalid_configuration, _}} = catch_exit(Config.load("\n", env))
      end)
    end
  end

  defp assert_invalid_setting(source, setting) do
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:shutdown, {:invalid_configuration, errors}} = catch_exit(Config.load(source, %{}))
        assert String.to_atom(setting) in errors
      end)

    assert log =~ "invalid configuration setting: #{setting}"
  end
end

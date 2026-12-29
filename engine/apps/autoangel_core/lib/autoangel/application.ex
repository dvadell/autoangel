defmodule Autoangel.Application do
  @moduledoc "Boots the Engine in dependency order and checkpoints on shutdown."
  use Application
  require Logger

  @impl true
  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
  def start(_type, _args) do
    explicit_config? = is_map(Application.get_env(:autoangel_core, :config))
    config = load_config()
    Application.put_env(:autoangel_core, :config, config, persistent: true)
    select_detector(config)
    Autoangel.Metrics.ensure_started()

    pool_size = get_in(config, [:workers, :pool_size]) || System.schedulers_online()

    state_store_path =
      get_in(config, [:state_store, :path]) || System.get_env("AUTOANGEL_STATE_PATH") ||
        "data/state"

    storage = configured_storage(config)
    # Only a configured backend has a Storage_Writer (none in Topology_A).
    storage_writer = if storage == :none, do: nil, else: Autoangel.Storage.Writer
    plugins = Map.get(config, :enabled_plugins, [])
    # A replay or test may supply a simulated clock (a 0-arity fun returning ms)
    # through `config :autoangel_core, :now`; production uses system time.
    clock = clock_opts()
    common = [config: config, pool_size: pool_size]

    children =
      if test_without_explicit_config?(explicit_config?) do
        []
      else
        Enum.reject(
          [
            %{id: Autoangel.Boot, start: {Autoangel.Boot, :start_link, [[]]}, type: :worker},
            Supervisor.child_spec(
              {Autoangel.HTTP.Listener,
               Keyword.merge(common, role: :control_api, name: Autoangel.HTTP.ControlListener)},
              id: :control_listener
            ),
            {Autoangel.StateStore, path: state_store_path},
            {Autoangel.SeriesRegistry,
             per_metric_limit: get_in(config, [:cardinality, :per_metric]) || 2_000,
             total_limit: get_in(config, [:cardinality, :total]) || 50_000,
             pool_size: pool_size},
            with_clock(
              {Autoangel.Workers,
               Keyword.merge(common,
                 state_store: Autoangel.StateStore,
                 decision_cfg: decision_cfg(config),
                 kernel_params: kernel_params(config),
                 sweep_interval: seconds(config, [:missing_data, :sweep_interval], 15),
                 scrape_status_table: :autoangel_scrape_status,
                 history: storage != :none,
                 seasonality_threshold: get_in(config, [:seasonality, :threshold]) || 0.3,
                 seasonality_interval:
                   1_000 * (get_in(config, [:seasonality, :interval]) || 21_600),
                 queue_capacity: 20_000,
                 max_batch: 2,
                 dispatcher: Autoangel.Alert.Dispatcher,
                 storage_writer: storage_writer
               )},
              clock
            ),
            with_clock(
              {Autoangel.Correlator.Supervisor,
               window_ms: seconds(config, [:correlation, :window], 600),
               pool_limit: get_in(config, [:correlation, :candidate_pool_limit]) || 20,
               support_threshold: get_in(config, [:correlation, :support_threshold]) || 2,
               storage_writer: storage_writer},
              clock
            ),
            with_clock(
              {Autoangel.Alert.Supervisor,
               plugins: plugins,
               state_store: Autoangel.StateStore,
               console_base_url: get_in(config, [:alerts, :console_base_url]),
               grouping_window_ms: seconds(config, [:correlation, :window], 600),
               max_candidates: get_in(config, [:alerts, :max_candidates]) || 5},
              clock
            ),
            {Autoangel.Feedback,
             state_store: Autoangel.StateStore, base_sensitivity: get_in(config, [:sensitivity])},
            plugin_children(plugins),
            storage_child(storage, config),
            scrape_child(config),
            {Autoangel.SelfMonitor,
             storage_configured?: storage != :none, plugins: plugins, config: config},
            {Autoangel.Background.Supervisor,
             backend: if(storage == :none, do: nil, else: storage),
             backend_config: backend_config(config)},
            {Autoangel.Checkpointer,
             state_store: Autoangel.StateStore,
             workers_supervisor: Autoangel.Workers,
             interval_ms: seconds(config, [:checkpoint_interval], 60),
             storage_writer: storage_writer},
            Supervisor.child_spec(
              {Autoangel.HTTP.Listener,
               Keyword.merge(common,
                 role: :ingest,
                 name: Autoangel.HTTP.IngestListener,
                 storage_writer: storage_writer,
                 self_monitor: Autoangel.SelfMonitor
               )},
              id: :ingest_listener
            )
          ],
          &is_nil/1
        )
      end

    if storage == :none do
      Logger.info(
        "Topology A: DET-5 seasonality, COR-7 lagged correlation and STE-4 warm start unavailable because no storage backend is configured"
      )
    end

    Supervisor.start_link(children, strategy: :one_for_one, name: Autoangel.Supervisor)
    |> case do
      {:ok, _pid} = result ->
        Autoangel.Boot.ready()

        if storage != :none,
          do: Autoangel.History.seed_pairs(window_ms: seconds(config, [:correlation, :window], 600))

        result

      error ->
        error
    end
  end

  @doc "The detection settings of the loaded configuration that every Worker applies."
  @spec decision_cfg(map()) :: map()
  def decision_cfg(config),
    do:
      Map.take(config, [
        :learning,
        :persistence,
        :missing_data,
        :drift,
        :sensitivity,
        :series_overrides
      ])

  # The configuration check already refused an unknown name, so this only fails
  # for a hand-built test configuration.
  defp select_detector(config) do
    name = get_in(config, [:detector, :name]) || Autoangel.Detector.default()

    case Autoangel.Detector.select(name) do
      {:ok, module} ->
        Logger.info("anomaly detector: #{name} (#{inspect(module)})")

      {:error, :unknown_detector} ->
        Logger.error("invalid configuration setting: detector")
        exit({:shutdown, {:invalid_configuration, [:detector]}})
    end
  end

  @doc "Kernel parameters from the level-shift and drift settings of the configuration."
  @spec kernel_params(map()) :: Autoangel.Kernel.Params.t()
  def kernel_params(config) do
    %Autoangel.Kernel.Params{
      level_shift_min_samples: get_in(config, [:level_shift, :min_samples]) || 10,
      longterm_window: get_in(config, [:drift, :window]) || 4_096
    }
  end

  @impl true
  def prep_stop(state) do
    case Process.whereis(Autoangel.Checkpointer) do
      nil ->
        state

      checkpointer ->
        try do
          case Autoangel.Checkpointer.checkpoint_now(checkpointer) do
            :ok ->
              state

            {:error, reason} ->
              Logger.error("final checkpoint write failure: #{inspect(reason)}")
              state
          end
        catch
          :exit, reason ->
            Logger.error("final checkpoint unavailable: #{inspect(reason)}")
            state
        end
    end
  end

  defp test_without_explicit_config?(explicit_config?) do
    Code.ensure_loaded?(Mix) and Mix.env() == :test and not explicit_config?
  end

  defp load_config do
    case Application.get_env(:autoangel_core, :config) do
      config when is_map(config) ->
        config

      source ->
        source = if is_binary(source), do: source, else: "\n"
        {:ok, config} = Autoangel.Config.load(source)
        config
    end
  end

  defp configured_storage(config) do
    case Autoangel.Storage.select_backend(config) do
      {:ok, :none} -> :none
      {:ok, backend} -> backend
      {:error, reason} -> exit({:shutdown, {:invalid_storage_configuration, reason}})
    end
  end

  defp clock_opts do
    case Application.get_env(:autoangel_core, :now) do
      # Under a simulated clock, real-time sweep timers would fire at arbitrary
      # simulated instants; the driver of simulated time sends sweeps instead.
      now when is_function(now, 0) -> [now: now, sweep_timer: false]
      _ -> []
    end
  end

  defp with_clock({module, opts}, clock), do: {module, opts ++ clock}

  defp storage_child(:none, _config), do: nil

  defp storage_child(backend, config) do
    {Autoangel.Storage.Supervisor,
     backend: backend,
     backend_config: backend_config(config),
     heartbeat_interval_ms: seconds(config, [:heartbeat_interval], 15),
     self_monitor: Autoangel.SelfMonitor}
  end

  # Background processes of enabled plugins (a plugin offers them through the
  # optional `children/1` callback), supervised on their own so a failure never
  # reaches detection.
  defp plugin_children(plugins) do
    specs =
      Enum.flat_map(plugins, fn %{module: module, config: config} ->
        Code.ensure_loaded(module)
        if function_exported?(module, :children, 1), do: module.children(config), else: []
      end)

    if specs == [],
      do: nil,
      else: %{
        id: :plugin_children,
        type: :supervisor,
        start: {Supervisor, :start_link, [specs, [strategy: :one_for_one]]}
      }
  end

  # The backend reads its own settings (retention windows, compression age) from
  # the storage section, so the sections that belong to it are added here.
  defp backend_config(config) do
    config
    |> Map.get(:storage, %{})
    |> Map.merge(Map.take(config, [:retention, :compression]))
  end

  defp scrape_child(config) do
    targets = Map.get(config, :scrape_targets, [])

    if targets == [],
      do: nil,
      else:
        {Autoangel.Scrape, targets: targets, processor_opts: [self_monitor: Autoangel.SelfMonitor]}
  end

  defp seconds(config, path, default) do
    case get_in(config, path) do
      value when is_number(value) -> round(value * 1_000)
      _ -> default * 1_000
    end
  end
end

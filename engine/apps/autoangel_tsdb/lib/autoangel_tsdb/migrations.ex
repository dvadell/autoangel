defmodule AutoangelTsdb.Migrations do
  @moduledoc "Idempotent, versioned SQL migrations owned by the Engine."

  # The Schema_Version is declared once, in the shared schema library that the
  # Console also reads. `@migration_versions` lists every `apply_one/3` clause;
  # `mix autoangel.schema_version_check` fails when the two disagree.
  @schema_version AutoangelSchema.version()
  @migration_versions [1, 2, 3, 4]

  @doc "The schema contract version supported by this backend (from `AutoangelSchema`)."
  @spec version() :: 4
  def version, do: @schema_version

  @doc "The version of the newest migration this module can apply."
  @spec newest_migration() :: 4
  def newest_migration, do: Enum.max(@migration_versions)

  @doc "`:ok` when the declared Schema_Version equals the newest migration."
  @spec check_version() :: :ok | {:error, %{declared: integer(), newest_migration: integer()}}
  def check_version, do: check_version(version(), newest_migration())

  @doc false
  @spec check_version(integer(), integer()) ::
          :ok | {:error, %{declared: integer(), newest_migration: integer()}}
  def check_version(same, same), do: :ok

  def check_version(declared, newest),
    do: {:error, %{declared: declared, newest_migration: newest}}

  @doc "Runs every pending migration. Each version is committed only after success."
  @spec run(Postgrex.conn(), keyword()) :: :ok | {:error, term()}
  def run(conn, opts \\ []) do
    with :ok <- ensure_version_table(conn),
         {:ok, current} <- current_version(conn),
         :ok <- reject_newer(current) do
      apply_pending(conn, current, opts)
    end
  rescue
    exception -> {:error, exception}
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  defp ensure_version_table(conn) do
    query = """
    CREATE TABLE IF NOT EXISTS schema_version (
      id boolean PRIMARY KEY DEFAULT true CHECK (id),
      version integer NOT NULL
    )
    """

    case Postgrex.query(conn, query, []) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, {:version_table, reason}}
    end
  end

  defp current_version(conn) do
    case Postgrex.query(conn, "SELECT version FROM schema_version WHERE id = true", []) do
      {:ok, %{rows: []}} -> {:ok, 0}
      {:ok, %{rows: [[version]]}} -> {:ok, version}
      {:error, reason} -> {:error, {:read_version, reason}}
    end
  end

  defp reject_newer(current) when current <= @schema_version, do: :ok
  defp reject_newer(current), do: {:error, {:unsupported_schema_version, current}}

  defp apply_pending(conn, current, opts) do
    Enum.reduce_while(
      if(current < @schema_version, do: (current + 1)..@schema_version, else: []),
      :ok,
      fn version, :ok ->
        case apply_one(conn, version, opts) do
          :ok -> {:cont, :ok}
          {:error, reason} -> {:halt, {:error, {:migration_failed, version, reason}}}
        end
      end
    )
  end

  defp apply_one(conn, 1, opts) do
    Postgrex.transaction(conn, fn tx ->
      with :ok <- query_ok(tx, "CREATE EXTENSION IF NOT EXISTS timescaledb", opts),
           :ok <- query_ok(tx, series_sql(), opts),
           :ok <- query_ok(tx, samples_sql(), opts),
           :ok <- query_ok(tx, batches_sql(), opts),
           :ok <- query_ok(tx, anomalies_sql(), opts),
           :ok <- query_ok(tx, status_sql(), opts),
           :ok <- query_ok(tx, insert_version_sql(1), opts) do
        :ok
      else
        {:error, reason} -> Postgrex.rollback(tx, reason)
      end
    end)
    |> transaction_result()
  end

  # Version 2 aligns the anomaly tables with the design contract: anomalies gain
  # kind, classification and learning; candidates carry jsonb evidence and the
  # weak-evidence marker, are keyed by (anomaly_id, rank) with ranks >= 1, and
  # each candidate Series appears once per Anomaly (Requirements 21.1, 38.5, 38.6).
  defp apply_one(conn, 2, opts) do
    Postgrex.transaction(conn, fn tx ->
      with :ok <- query_ok(tx, anomalies_v2_sql(), opts),
           :ok <- query_ok(tx, insert_version_sql(2), opts) do
        :ok
      else
        {:error, reason} -> Postgrex.rollback(tx, reason)
      end
    end)
    |> transaction_result()
  end

  # Version 3 names the engine_status columns as the design contract does,
  # (ts, version), and indexes the latest Heartbeat (Requirement 41.2).
  defp apply_one(conn, 3, opts) do
    Postgrex.transaction(conn, fn tx ->
      with :ok <- query_ok(tx, engine_status_v3_sql(), opts),
           :ok <- query_ok(tx, insert_version_sql(3), opts) do
        :ok
      else
        {:error, reason} -> Postgrex.rollback(tx, reason)
      end
    end)
    |> transaction_result()
  end

  # Version 4 adds the data of graphs (title, notes, units, limits) and graph
  # events, for Angelweb-style probes and pages.
  defp apply_one(conn, 4, opts) do
    Postgrex.transaction(conn, fn tx ->
      with :ok <- query_ok(tx, graphs_v4_sql(), opts),
           :ok <- query_ok(tx, insert_version_sql(4), opts) do
        :ok
      else
        {:error, reason} -> Postgrex.rollback(tx, reason)
      end
    end)
    |> transaction_result()
  end

  defp graphs_v4_sql do
    """
    CREATE TABLE IF NOT EXISTS graph_meta (
      name text PRIMARY KEY,
      title text NOT NULL DEFAULT '',
      notes text NOT NULL DEFAULT '',
      units text,
      graph_type text,
      min_value double precision,
      max_value double precision,
      inserted_at timestamptz NOT NULL DEFAULT now(),
      updated_at timestamptz NOT NULL DEFAULT now()
    );
    CREATE TABLE IF NOT EXISTS graph_events (
      id bigserial PRIMARY KEY,
      name text NOT NULL,
      text text NOT NULL,
      ts timestamptz NOT NULL DEFAULT now()
    );
    CREATE INDEX IF NOT EXISTS graph_events_name_ts_idx ON graph_events (name, ts DESC)
    """
  end

  defp query_ok(conn, sql, opts) do
    Enum.reduce_while(String.split(sql, ~r/;\s*/, trim: true), :ok, fn statement, :ok ->
      case Postgrex.query(conn, statement, [], timeout: Keyword.get(opts, :timeout, 15_000)) do
        {:ok, _} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp transaction_result({:ok, :ok}), do: :ok
  defp transaction_result({:error, reason}), do: {:error, reason}

  defp series_sql do
    """
    CREATE TABLE IF NOT EXISTS series (
      id uuid PRIMARY KEY,
      name text NOT NULL,
      labels jsonb NOT NULL DEFAULT '{}'::jsonb,
      kind text NOT NULL CHECK (kind IN ('counter', 'gauge')),
      status text NOT NULL CHECK (status IN ('learning', 'healthy', 'anomalous', 'silent')),
      inserted_at timestamptz NOT NULL DEFAULT now(),
      UNIQUE (name, labels)
    )
    """
  end

  defp samples_sql do
    """
    CREATE TABLE IF NOT EXISTS samples (
      series_id uuid NOT NULL REFERENCES series(id) ON DELETE CASCADE,
      ts timestamptz NOT NULL,
      value double precision NOT NULL
    );
    SELECT create_hypertable('samples', 'ts', if_not_exists => TRUE);
    CREATE INDEX IF NOT EXISTS samples_series_ts_idx ON samples (series_id, ts DESC)
    """
  end

  defp batches_sql do
    """
    CREATE TABLE IF NOT EXISTS ingest_batches (
      batch_id uuid PRIMARY KEY,
      written_at timestamptz NOT NULL DEFAULT now()
    )
    """
  end

  defp anomalies_sql do
    """
    CREATE TABLE IF NOT EXISTS anomalies (
      id uuid PRIMARY KEY,
      series_id uuid NOT NULL REFERENCES series(id) ON DELETE CASCADE,
      start_time timestamptz NOT NULL,
      end_time timestamptz,
      score double precision,
      observed double precision,
      expected_lower double precision,
      expected_upper double precision,
      baseline_type text,
      status text NOT NULL,
      inserted_at timestamptz NOT NULL DEFAULT now()
    );
    CREATE TABLE IF NOT EXISTS anomaly_candidates (
      anomaly_id uuid NOT NULL REFERENCES anomalies(id) ON DELETE CASCADE,
      series_id uuid NOT NULL REFERENCES series(id) ON DELETE CASCADE,
      rank integer NOT NULL,
      evidence double precision NOT NULL,
      PRIMARY KEY (anomaly_id, series_id)
    );
    CREATE INDEX IF NOT EXISTS anomalies_series_start_idx ON anomalies (series_id, start_time DESC)
    """
  end

  defp anomalies_v2_sql do
    """
    ALTER TABLE anomalies ADD COLUMN IF NOT EXISTS kind text NOT NULL DEFAULT 'value';
    ALTER TABLE anomalies ADD COLUMN IF NOT EXISTS classification text;
    ALTER TABLE anomalies ADD COLUMN IF NOT EXISTS learning boolean NOT NULL DEFAULT false;
    ALTER TABLE anomaly_candidates DROP CONSTRAINT IF EXISTS anomaly_candidates_pkey;
    ALTER TABLE anomaly_candidates DROP COLUMN IF EXISTS evidence;
    ALTER TABLE anomaly_candidates ADD COLUMN evidence jsonb NOT NULL DEFAULT '{}'::jsonb;
    ALTER TABLE anomaly_candidates ALTER COLUMN evidence DROP DEFAULT;
    ALTER TABLE anomaly_candidates ADD COLUMN IF NOT EXISTS weak boolean NOT NULL DEFAULT false;
    ALTER TABLE anomaly_candidates ALTER COLUMN weak DROP DEFAULT;
    ALTER TABLE anomaly_candidates ADD CONSTRAINT anomaly_candidates_rank_check CHECK (rank >= 1);
    ALTER TABLE anomaly_candidates ADD PRIMARY KEY (anomaly_id, rank);
    ALTER TABLE anomaly_candidates ADD CONSTRAINT anomaly_candidates_series_unique UNIQUE (anomaly_id, series_id)
    """
  end

  defp engine_status_v3_sql do
    """
    ALTER TABLE engine_status RENAME COLUMN heartbeat_at TO ts;
    ALTER TABLE engine_status RENAME COLUMN engine_version TO version;
    CREATE INDEX IF NOT EXISTS engine_status_ts_idx ON engine_status (ts DESC)
    """
  end

  defp status_sql do
    """
    CREATE TABLE IF NOT EXISTS engine_status (
      heartbeat_at timestamptz NOT NULL,
      engine_version text NOT NULL
    );
    CREATE TABLE IF NOT EXISTS baseline_bands (
      series_id uuid NOT NULL REFERENCES series(id) ON DELETE CASCADE,
      ts timestamptz NOT NULL,
      lower_bound double precision,
      upper_bound double precision,
      baseline_type text,
      PRIMARY KEY (series_id, ts)
    );
    SELECT create_hypertable('baseline_bands', 'ts', if_not_exists => TRUE);
    CREATE MATERIALIZED VIEW IF NOT EXISTS samples_1m WITH (timescaledb.continuous) AS
      SELECT series_id, time_bucket(INTERVAL '1 minute', ts) AS bucket,
             min(value) FILTER (WHERE value NOT IN ('NaN'::double precision, 'Infinity'::double precision, '-Infinity'::double precision)) AS minimum,
             max(value) FILTER (WHERE value NOT IN ('NaN'::double precision, 'Infinity'::double precision, '-Infinity'::double precision)) AS maximum,
             avg(value) FILTER (WHERE value NOT IN ('NaN'::double precision, 'Infinity'::double precision, '-Infinity'::double precision)) AS mean,
             count(value) FILTER (WHERE value NOT IN ('NaN'::double precision, 'Infinity'::double precision, '-Infinity'::double precision)) AS sample_count
      FROM samples GROUP BY series_id, bucket WITH NO DATA;
    CREATE MATERIALIZED VIEW IF NOT EXISTS samples_1h WITH (timescaledb.continuous) AS
      SELECT series_id, time_bucket(INTERVAL '1 hour', ts) AS bucket,
             min(value) FILTER (WHERE value NOT IN ('NaN'::double precision, 'Infinity'::double precision, '-Infinity'::double precision)) AS minimum,
             max(value) FILTER (WHERE value NOT IN ('NaN'::double precision, 'Infinity'::double precision, '-Infinity'::double precision)) AS maximum,
             avg(value) FILTER (WHERE value NOT IN ('NaN'::double precision, 'Infinity'::double precision, '-Infinity'::double precision)) AS mean,
             count(value) FILTER (WHERE value NOT IN ('NaN'::double precision, 'Infinity'::double precision, '-Infinity'::double precision)) AS sample_count
      FROM samples GROUP BY series_id, bucket WITH NO DATA;
    CREATE MATERIALIZED VIEW IF NOT EXISTS baseline_bands_1h WITH (timescaledb.continuous) AS
      SELECT series_id, time_bucket(INTERVAL '1 hour', ts) AS bucket,
             min(lower_bound) AS minimum, max(upper_bound) AS maximum,
             avg(lower_bound) AS mean, count(*) AS sample_count
      FROM baseline_bands GROUP BY series_id, bucket WITH NO DATA;
    """
  end

  defp insert_version_sql(version),
    do:
      "INSERT INTO schema_version (id, version) VALUES (true, #{version}) ON CONFLICT (id) DO UPDATE SET version = EXCLUDED.version"
end

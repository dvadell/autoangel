defmodule Console.Live.EngineStatus do
  @moduledoc """
  `on_mount` hook for every page. It reads the latest Heartbeat and the Engine's
  `/readyz` on mount and every 10 s, sets `@status`, and handles the shared
  `"feedback"` event (one Control_API request per press, aimed at the page's
  `@feedback_target`). Database or Engine failures never stop the page.
  """
  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView

  alias Console.{Banner, Data, EngineClient}

  @tick_ms 10_000

  def on_mount(:default, _params, _session, socket) do
    socket =
      socket
      |> assign(:status, status(connected?(socket)))
      |> assign(:feedback_result, nil)
      |> assign(:feedback_target, nil)
      |> attach_hook(:engine_status_tick, :handle_info, &tick/2)
      |> attach_hook(:feedback, :handle_event, &feedback/3)

    if connected?(socket), do: Process.send_after(self(), :console_tick, @tick_ms)
    {:cont, socket}
  end

  defp tick(:console_tick, socket) do
    Process.send_after(self(), :console_tick, @tick_ms)
    {:halt, assign(socket, :status, status(true))}
  end

  defp tick(_message, socket), do: {:cont, socket}

  defp feedback("feedback", %{"action" => label}, socket) do
    result =
      with {:ok, action} <- EngineClient.api_action(label),
           %{} = target <- socket.assigns.feedback_target,
           true <- socket.assigns.status.engine_ready || :not_ready,
           :ok <- EngineClient.impl().feedback(action, target) do
        {:ok, label}
      else
        :error -> {:error, "unknown action"}
        nil -> {:error, "nothing to apply it to"}
        :not_ready -> {:error, "the Engine is not ready"}
        {:error, reason} -> {:error, reason}
      end

    {:halt, assign(socket, :feedback_result, result)}
  end

  defp feedback(_event, _params, socket), do: {:cont, socket}

  @doc false
  def status(check_engine?) do
    now = DateTime.utc_now()
    threshold = Application.get_env(:autoangel_console, :engine_not_reporting_seconds, 60)

    heartbeat =
      case Data.impl().latest_heartbeat() do
        {:ok, ts} -> ts
        {:error, :database} -> nil
      end

    %{
      heartbeat: heartbeat,
      not_reporting: Banner.not_reporting?(heartbeat, now, threshold),
      engine_ready: check_engine? and EngineClient.impl().ready?()
    }
  end
end

defmodule Console.AnomalyListLive do
  @moduledoc "`/`: open Anomalies and those ended within the recent period, with stored candidates."
  use Phoenix.LiveView

  import Console.Components

  alias Console.Data

  @impl true
  def mount(_params, _session, socket) do
    now = DateTime.utc_now()
    recent = Application.get_env(:autoangel_console, :recent_seconds, 86_400)

    loaded =
      with {:ok, anomalies} <- Data.impl().list_anomalies(now, recent),
           {:ok, candidates} <- Data.impl().candidates(Enum.map(anomalies, & &1.id)) do
        {:ok, anomalies, candidates}
      end

    socket =
      case loaded do
        {:ok, anomalies, candidates} ->
          assign(socket, anomalies: anomalies, candidates: candidates, error: false)

        {:error, :database} ->
          assign(socket, anomalies: [], candidates: %{}, error: true)
      end

    {:ok, assign(socket, recent_hours: div(recent, 3600))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.page status={@status}>
      <h1>Anomalies</h1>
      <p :if={@error} class="error" role="alert" id="db-error">
        The database could not be read. Try again shortly.
      </p>
      <p :if={!@error and @anomalies == []} id="empty">
        No open Anomalies and none ended in the last {@recent_hours} hours.
      </p>
      <table :if={@anomalies != []} id="anomalies">
        <thead>
          <tr>
            <th scope="col"><.tip id="series">Series</.tip></th>
            <th scope="col"><.tip id="state" label="State" /></th>
            <th scope="col"><.tip id="kind" label="Kind" /></th>
            <th scope="col">Start</th>
            <th scope="col">End</th>
            <th scope="col"><.tip id="score">anomaly score</.tip></th>
            <th scope="col"><.tip id="observed">Observed</.tip></th>
            <th scope="col"><.tip id="expected">Expected</.tip></th>
            <th scope="col"><.tip id="baseline">Baseline</.tip></th>
            <th scope="col"><.tip id="candidates">Candidates</.tip></th>
          </tr>
        </thead>
        <tbody>
          <tr :for={a <- @anomalies} id={"anomaly-#{a.id}"}>
            <td><a href={"/anomalies/#{a.id}"}>{series_label(a.series)}</a></td>
            <td>
              <.tip id={if a.end_time, do: "state-ended", else: "state-open"}>
                {if a.end_time, do: "ended", else: "open"}
              </.tip>
              <.tip :if={a.learning} id="learning">(learning)</.tip>
            </td>
            <td>
              <.tip id={Console.Glossary.kind_id(a.kind)}>{a.kind}</.tip><span :if={a.classification}> (<.tip id={Console.Glossary.class_id(a.classification)}>{a.classification}</.tip>)</span>
            </td>
            <td>{format_time(a.start_time)}</td>
            <td>{format_time(a.end_time)}</td>
            <td>{number(a.score)}</td>
            <td>{number(a.observed)}</td>
            <td>{number(a.expected_lower)} to {number(a.expected_upper)}</td>
            <td><.tip id={Console.Glossary.baseline_id(a.baseline_type)}>{a.baseline_type || "—"}</.tip></td>
            <td><.candidates list={Map.get(@candidates, a.id, [])} /></td>
          </tr>
        </tbody>
      </table>
    </.page>
    """
  end

  attr(:list, :list, required: true)

  def candidates(assigns) do
    ~H"""
    <span :if={@list == []} class="no-candidates">No correlated candidates were stored.</span>
    <ol :if={@list != []}>
      <li :for={c <- Enum.sort_by(@list, & &1.rank)}>
        {series_label(c.series)}
        <span :if={c.weak} class="weak">(weak evidence)</span>
      </li>
    </ol>
    """
  end
end

defmodule Console.GraphsLive.Index do
  @moduledoc """
  `/graphs`: the Angelweb list. One row per Series with a status icon (ok, not ok,
  no data), its name and a sparkline of its last values; a filter box. Each row
  opens the Series page.
  """
  use Phoenix.LiveView

  import Console.Components

  alias Console.GraphStatus

  @impl true
  def mount(params, _session, socket), do: {:ok, load(socket, Map.get(params, "q", ""))}

  @impl true
  def handle_event("filter", %{"q" => term}, socket), do: {:noreply, load(socket, term)}

  defp load(socket, term) do
    case Console.Data.impl().graphs(term) do
      {:ok, rows} ->
        rows = Enum.map(rows, &Map.put(&1, :graph_status, GraphStatus.status(&1)))
        assign(socket, term: term, rows: rows, error: false)

      {:error, :database} ->
        assign(socket, term: term, rows: [], error: true)
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.page status={@status}>
      <h1>Graphs</h1>
      <form phx-change="filter" phx-submit="filter" id="filter">
        <label for="q">Filter graphs</label>
        <input
          type="search"
          id="q"
          name="q"
          value={@term}
          phx-debounce="300"
          autocomplete="off"
          placeholder="Filter graphs..."
        />
      </form>
      <p :if={@error} class="error" role="alert" id="db-error">
        The database could not be read. Your filter “{@term}” is kept; try again shortly.
      </p>
      <p :if={!@error and @rows == [] and @term != ""} id="no-match">No graphs match “{@term}”.</p>
      <p :if={!@error and @rows == [] and @term == ""} id="empty">No graphs are stored yet.</p>
      <div :if={@rows != []} class="graphs-table" id="graphs">
        <div class="graphs-table__head" aria-hidden="true">
          <div class="graphs-table__cols">
            <span class="graphs-table__status">Status</span>
            <span>Name</span>
          </div>
          <span>Preview</span>
        </div>
        <ul class="graphs-table__list">
          <li :for={r <- @rows} id={"graph-#{r.series.id}"}>
            <a href={"/series/#{r.series.id}"} class="graph-row">
              <span class="graphs-table__cols">
                <span class="graphs-table__status"><.status_icon status={r.graph_status} /></span>
                <span class="graph-row__name" title={series_label(r.series)}>{r.series.name}</span>
              </span>
              <.sparkline values={r.spark} />
            </a>
          </li>
        </ul>
      </div>
    </.page>
    """
  end
end

defmodule Console.GraphsLive.Show do
  @moduledoc """
  `/graphs/:name`: the Angelweb address of a graph. One Series with that exact
  name goes straight to its page. Several (for example one per `reporter`) are
  listed to choose from.
  """
  use Phoenix.LiveView

  import Console.Components

  @impl true
  def mount(%{"name" => name}, _session, socket) do
    case Console.Data.impl().list_series(name) do
      {:ok, found} ->
        case Enum.filter(found, &(&1.name == name)) do
          [only] ->
            {:ok,
             push_navigate(assign(socket, name: name, matches: [], error: false),
               to: "/series/#{only.id}"
             )}

          matches ->
            {:ok, assign(socket, name: name, matches: matches, error: false)}
        end

      {:error, :database} ->
        {:ok, assign(socket, name: name, matches: [], error: true)}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.page status={@status}>
      <h1>{@name}</h1>
      <p :if={@error} class="error" role="alert" id="db-error">
        The database could not be read. Try again shortly.
      </p>
      <p :if={!@error and @matches == []} id="not-found">No graph is named “{@name}”.</p>
      <ul :if={@matches != []} id="matches">
        <li :for={s <- @matches}><a href={"/series/#{s.id}"}>{series_label(s)}</a></li>
      </ul>
    </.page>
    """
  end
end

defmodule Console.SeriesLive.Index do
  @moduledoc "`/series`: every Series with its stored status; case-sensitive substring search."
  use Phoenix.LiveView

  import Console.Components

  @impl true
  def mount(params, _session, socket), do: {:ok, load(socket, Map.get(params, "q", ""))}

  @impl true
  def handle_event("search", %{"q" => term}, socket), do: {:noreply, load(socket, term)}

  defp load(socket, term) do
    case Console.Data.impl().list_series(term) do
      {:ok, series} -> assign(socket, term: term, series: series, error: false)
      {:error, :database} -> assign(socket, term: term, series: [], error: true)
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.page status={@status}>
      <h1>Series</h1>
      <form phx-change="search" phx-submit="search" id="search">
        <label for="q">Search name, label name or label value (case-sensitive)</label>
        <input type="search" id="q" name="q" value={@term} phx-debounce="300" autocomplete="off" />
      </form>
      <p :if={@error} class="error" role="alert" id="db-error">
        The database could not be read. Your search “{@term}” is kept; try again shortly.
      </p>
      <p :if={!@error and @series == [] and @term != ""} id="no-match">
        No Series match “{@term}”.
      </p>
      <p :if={!@error and @series == [] and @term == ""} id="empty">No Series are stored yet.</p>
      <table :if={@series != []} id="series">
        <thead>
          <tr><th scope="col">Series</th><th scope="col">Kind</th><th scope="col">Status</th></tr>
        </thead>
        <tbody>
          <tr :for={s <- @series} id={"series-#{s.id}"}>
            <td><a href={"/series/#{s.id}"}>{series_label(s)}</a></td>
            <td>{s.kind}</td>
            <td>{s.status}</td>
          </tr>
        </tbody>
      </table>
    </.page>
    """
  end
end

defmodule Console.SeriesLive.Show do
  @moduledoc """
  `/series/:id`: chart over a chosen range with band and Anomaly markers,
  feedback, the Series' details (stored first and last samples, the Engine's
  view) and a form that asks the Engine how a test value would be judged.
  """
  use Phoenix.LiveView

  import Console.Components

  alias Console.{Chart, Data, EngineClient}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    socket =
      case Ecto.UUID.cast(id) do
        {:ok, uuid} -> lookup(socket, uuid)
        :error -> assign(socket, series: nil, error: nil)
      end

    {:ok, socket}
  end

  defp lookup(socket, id) do
    case Data.impl().series([id]) do
      {:ok, [series | _]} ->
        socket
        |> assign(
          series: series,
          error: nil,
          feedback_target: EngineClient.series_target(series),
          test_input: %{"value" => "", "at" => ""},
          test_result: nil,
          playing: true,
          chart_version: 0,
          editing: false,
          edit_result: nil,
          pending_meta: nil
        )
        |> load_info()
        |> load_graph()
        |> schedule_tick()

      {:ok, []} ->
        assign(socket, series: nil, error: nil)

      {:error, :database} ->
        assign(socket, series: nil, error: :database)
    end
  end

  @impl true
  def handle_params(params, _uri, %{assigns: %{series: %{}}} = socket) do
    label = if List.keymember?(Chart.ranges(), params["range"], 0), do: params["range"], else: "24h"
    {:noreply, socket |> assign(range: label) |> load_chart()}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @tick_ms 10_000

  # The chart over the chosen range, ending now.
  defp load_chart(%{assigns: %{series: series, range: label}} = socket) do
    now = DateTime.utc_now()
    from = DateTime.add(now, -Chart.range_seconds(label), :second)
    socket = assign(socket, from: from, to: now)

    case Data.impl().chart(series, from, now, now, []) do
      {:ok, chart} -> assign(socket, chart: chart, chart_error: false)
      {:error, :database} -> assign(socket, chart: nil, chart_error: true)
    end
  end

  # The graph's title, notes and newest events.
  defp load_graph(socket) do
    case Data.impl().graph_info(socket.assigns.series.name, 10) do
      {:ok, %{meta: meta, events: events}} ->
        settle_pending(socket, meta, events)

      {:error, :database} ->
        assign(socket, meta: nil, events: [])
    end
  end

  # The Engine stores a saved title a moment later. Until the database shows it,
  # the saved text stays on the page, so a refresh tick cannot put the old title back.
  defp settle_pending(socket, meta, events) do
    case socket.assigns.pending_meta do
      %{fields: fields, until: until} ->
        stored = Map.take(meta || %{}, [:title, :notes])
        wanted = %{title: fields["title"], notes: fields["notes"]}

        if stored == wanted or System.monotonic_time(:second) > until do
          assign(socket, meta: meta, events: events, pending_meta: nil)
        else
          assign(socket, meta: Map.merge(meta || %{}, wanted), events: events)
        end

      nil ->
        assign(socket, meta: meta, events: events)
    end
  end

  defp schedule_tick(socket) do
    if connected?(socket), do: Process.send_after(self(), :tick, @tick_ms)
    socket
  end

  @impl true
  def handle_info(:tick, %{assigns: %{series: %{}}} = socket) do
    socket = schedule_tick(socket)

    if socket.assigns.playing do
      socket = socket |> load_chart() |> load_graph() |> update(:chart_version, &(&1 + 1))
      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  # Stored first and last samples come from the database; what the Engine knows
  # (status, pattern, level shift) from its Control_API, only once connected.
  defp load_info(socket) do
    edges =
      case Data.impl().sample_edges(socket.assigns.series) do
        {:ok, edges} -> edges
        {:error, :database} -> :error
      end

    detail =
      if connected?(socket),
        do: EngineClient.impl().detail(socket.assigns.feedback_target),
        else: nil

    assign(socket, edges: edges, detail: detail)
  end

  @impl true
  def handle_event("evaluate", params, socket) do
    input = Map.take(params, ["value", "at"])

    result =
      with {:ok, value, ts} <- Console.TestValue.parse(input),
           true <- socket.assigns.status.engine_ready || {:error, "the Engine is not ready"} do
        EngineClient.impl().evaluate(socket.assigns.feedback_target, value, ts)
      end

    {:noreply, assign(socket, test_input: input, test_result: result)}
  end

  def handle_event("refresh-info", _params, socket), do: {:noreply, load_info(socket)}

  def handle_event("toggle-play", _params, socket),
    do: {:noreply, assign(socket, playing: not socket.assigns.playing)}

  def handle_event("toggle-edit", _params, socket),
    do: {:noreply, assign(socket, editing: not socket.assigns.editing, edit_result: nil)}

  # The Engine writes the title and notes to the database a moment later, so the
  # page shows what was saved without waiting for the next read.
  def handle_event("save-graph", params, socket) do
    fields = %{"title" => String.trim(params["title"] || ""), "notes" => params["notes"] || ""}

    case EngineClient.impl().graph_update(socket.assigns.series.name, fields) do
      :ok ->
        meta =
          Map.merge(socket.assigns.meta || %{}, %{title: fields["title"], notes: fields["notes"]})

        pending = %{fields: fields, until: System.monotonic_time(:second) + 120}

        {:noreply,
         assign(socket,
           meta: meta,
           pending_meta: pending,
           editing: false,
           edit_result: {:ok, "saved"}
         )}

      {:error, reason} ->
        {:noreply, assign(socket, edit_result: {:error, reason})}
    end
  end

  @impl true
  def render(%{series: nil} = assigns) do
    ~H"""
    <.page status={@status}>
      <h1>Series</h1>
      <p :if={@error == :database} class="error" role="alert" id="db-error">
        The database could not be read. Try again shortly.
      </p>
      <p :if={@error != :database} id="not-found">This Series was not found.</p>
    </.page>
    """
  end

  def render(assigns) do
    ~H"""
    <.page status={@status}>
      <h1>{graph_title(@meta, @series)}</h1>
      <p :if={graph_title(@meta, @series) != series_label(@series)} class="weak">
        {series_label(@series)}
      </p>
      <p>Kind: {@series.kind}. Status: {@series.status}.</p>
      <div class="graph-tools">
        <button type="button" phx-click="toggle-edit" id="edit-toggle">
          {if @editing, do: "cancel", else: "edit title and notes"}
        </button>
        <button type="button" phx-click="toggle-play" id="play-toggle" aria-pressed={to_string(@playing)}>
          {if @playing, do: "⏸ pause live", else: "▶ play live"}
        </button>
      </div>
      <form :if={@editing} phx-submit="save-graph" id="graph-form">
        <label for="graph-title">Title</label>
        <input type="text" id="graph-title" name="title" value={(@meta && @meta[:title]) || ""} maxlength="200" />
        <label for="graph-notes">Notes</label>
        <textarea id="graph-notes" name="notes" rows="5" maxlength="10000">{(@meta && @meta[:notes]) || ""}</textarea>
        <button type="submit" phx-disable-with="Saving…" disabled={!@status.engine_ready}>save</button>
        <span :if={!@status.engine_ready}>Saving is unavailable: the Engine is not ready.</span>
      </form>
      <p :if={match?({:ok, _}, @edit_result)} class="notice" role="status">Saved.</p>
      <p :if={match?({:error, _}, @edit_result)} class="error" role="alert">
        Not saved: {elem(@edit_result, 1)}.
      </p>
      <.feedback_buttons status={@status} result={@feedback_result} />
      <nav aria-label="Range" id="ranges">
        <.link
          :for={{label, _} <- Console.Chart.ranges()}
          patch={"/series/#{@series.id}?range=#{label}"}
          aria-current={if label == @range, do: "true", else: "false"}
        >
          {label}
        </.link>
      </nav>
      <p :if={@chart_error} class="error" role="alert" id="db-error">
        The chart data could not be read. Try again shortly.
      </p>
      <p :if={@chart && @chart.points == []} id="no-data">No data in this range.</p>
      <.chart
        :if={@chart && @chart.points != []}
        chart={@chart}
        from={@from}
        to={@to}
        label={series_label(@series)}
        version={@chart_version}
      />
      <p :if={@series.kind == "counter"}>Counter values are shown as a per-second rate.</p>
      <section :if={@meta && @meta[:notes] not in [nil, ""]} id="notes">
        <h2>Notes</h2>
        <p style="white-space: pre-wrap">{@meta[:notes]}</p>
      </section>
      <section id="events">
        <h2>Events</h2>
        <p :if={@events == []}>No events.</p>
        <ul :if={@events != []}>
          <li :for={e <- @events}>{format_time(e.ts)}: {e.text}</li>
        </ul>
      </section>
      <.series_info edges={@edges} detail={@detail} />
      <.test_value status={@status} input={@test_input} result={@test_result} />
    </.page>
    """
  end
end

defmodule Console.AnomalyLive.Show do
  @moduledoc "`/anomalies/:id`: every stored field, a chart around the Anomaly, candidates, feedback."
  use Phoenix.LiveView

  import Console.Components

  alias Console.{Data, EngineClient}

  @margin 3_600

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    socket =
      case Data.impl().anomaly(id) do
        {:ok, nil} -> assign(socket, anomaly: nil, error: :not_found)
        {:ok, anomaly} -> loaded(socket, anomaly)
        {:error, :database} -> assign(socket, anomaly: nil, error: :database)
      end

    {:ok, socket}
  end

  defp loaded(socket, anomaly) do
    now = DateTime.utc_now()
    from = DateTime.add(anomaly.start_time, -@margin, :second)
    to = if anomaly.end_time, do: DateTime.add(anomaly.end_time, @margin, :second), else: now
    to = if DateTime.compare(to, now) == :gt, do: now, else: to

    chart =
      case anomaly.series && Data.impl().chart(anomaly.series, from, to, now, []) do
        {:ok, chart} -> chart
        _ -> nil
      end

    candidates =
      case Data.impl().candidates([anomaly.id]) do
        {:ok, map} -> {:ok, Map.get(map, anomaly.id, [])}
        {:error, :database} -> :error
      end

    target = if anomaly.series, do: EngineClient.series_target(anomaly.series)

    assign(socket,
      anomaly: anomaly,
      error: nil,
      chart: chart,
      from: from,
      to: to,
      candidates: candidates,
      feedback_target: target
    )
  end

  @impl true
  def render(%{anomaly: nil} = assigns) do
    ~H"""
    <.page status={@status}>
      <h1>Anomaly</h1>
      <p :if={@error == :database} class="error" role="alert" id="db-error">
        The database could not be reached. Try again shortly.
      </p>
      <p :if={@error == :not_found} id="not-found">This Anomaly was not found.</p>
    </.page>
    """
  end

  def render(assigns) do
    ~H"""
    <.page status={@status}>
      <h1>Anomaly on {series_label(@anomaly.series)}</h1>
      <dl id="fields">
        <dt>State</dt><dd>{if @anomaly.end_time, do: "ended", else: "open"}</dd>
        <dt>Kind</dt><dd><.tip id={Console.Glossary.kind_id(@anomaly.kind)}>{@anomaly.kind}</.tip></dd>
        <dt>Classification</dt>
        <dd>
          <.tip id={Console.Glossary.class_id(@anomaly.classification)}>{@anomaly.classification || "—"}</.tip>
        </dd>
        <dt>Start</dt><dd>{format_time(@anomaly.start_time)}</dd>
        <dt>End</dt><dd>{format_time(@anomaly.end_time)}</dd>
        <dt><.tip id="score">anomaly score</.tip></dt><dd>{number(@anomaly.score)}</dd>
        <dt>Observed</dt><dd>{number(@anomaly.observed)}</dd>
        <dt>Expected</dt>
        <dd>{number(@anomaly.expected_lower)} to {number(@anomaly.expected_upper)}</dd>
        <dt><.tip id="baseline">Baseline</.tip></dt>
        <dd><.tip id={Console.Glossary.baseline_id(@anomaly.baseline_type)}>{@anomaly.baseline_type || "—"}</.tip></dd>
        <dt><.tip id="learning">Learning</.tip></dt><dd>{if @anomaly.learning, do: "yes", else: "no"}</dd>
        <dt><.tip id="stored-status">Stored status</.tip></dt><dd>{@anomaly.status}</dd>
      </dl>
      <.feedback_buttons status={@status} result={@feedback_result} />
      <h2>Chart</h2>
      <p :if={is_nil(@chart)} class="error" role="alert">The chart data could not be read.</p>
      <p :if={@chart && @chart.points == []} id="no-data">No data around this Anomaly.</p>
      <.chart
        :if={@chart && @chart.points != []}
        chart={@chart}
        from={@from}
        to={@to}
        label={series_label(@anomaly.series)}
      />
      <h2>Correlated candidates</h2>
      <p :if={@candidates == :error} class="error" role="alert">
        The candidates could not be read.
      </p>
      <Console.AnomalyListLive.candidates :if={@candidates != :error} list={elem(@candidates, 1)} />
    </.page>
    """
  end
end

defmodule Console.HelpLive do
  @moduledoc """
  `/help`: every state, kind, score, Baseline and correlation word the Console shows,
  in plain language. The text lives in `Console.Glossary`.
  """
  use Phoenix.LiveView

  import Console.Components

  alias Console.Glossary

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, sections: Glossary.sections())}

  @impl true
  def render(assigns) do
    ~H"""
    <.page status={@status}>
      <h1>Help</h1>
      <p>What the words on these pages mean.</p>
      <ul id="help-toc">
        <li :for={s <- @sections}><a href={"#section-#{slug(s.title)}"}>{s.title}</a></li>
      </ul>
      <section :for={s <- @sections} id={"section-#{slug(s.title)}"}>
        <h2>{s.title}</h2>
        <dl class="glossary">
          <div :for={e <- s.entries} id={e.id} class="glossary__entry">
            <dt>{e.term}</dt>
            <dd><strong>{e.short}</strong> {e.long}</dd>
          </div>
        </dl>
      </section>
    </.page>
    """
  end

  defp slug(title), do: title |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-")
end

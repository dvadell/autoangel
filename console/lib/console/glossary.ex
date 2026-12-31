defmodule Console.Glossary do
  @moduledoc """
  The words the Console shows, explained. One source for the `/help` page and for the
  hover tips on the Anomalies table. Facts come from `specs/detection.md` and the
  Engine's detection code (`kernel/scoring.ex`, `detect/decision.ex`, `correlate.ex`).
  """

  @type entry :: %{id: String.t(), term: String.t(), short: String.t(), long: String.t()}
  @type section :: %{title: String.t(), entries: [entry()]}

  @sections [
    %{
      title: "The basics",
      entries: [
        %{
          id: "series",
          term: "Series",
          short: "One metric stream: a name plus labels, with its values over time.",
          long:
            "A Series is one stream of numbers. It is named by the metric name and its labels, " <>
              "for example cpu_load{host=\"web1\"}. Two different label sets are two Series. " <>
              "Nobody has to set a Series up: the first value that arrives creates it."
        },
        %{
          id: "anomaly",
          term: "Anomaly",
          short: "A stretch of time when a Series looked wrong.",
          long:
            "An Anomaly has a start, maybe an end, and a kind that says what was wrong. " <>
              "One odd value alone never opens one: the value must stay odd for 3 values in a " <>
              "row, or for 5 minutes. Each Anomaly also keeps the value seen, the range that was " <>
              "expected, and a score."
        },
        %{
          id: "baseline",
          term: "Baseline",
          short: "What \"normal\" looks like for this Series. Every value is compared to it.",
          long:
            "The Baseline is the Engine's picture of normal: a middle value and how far values " <>
              "usually stray from it. The Engine learns it from the Series' own past. " <>
              "It rebuilds the Baseline after a level shift. Values that were flagged are not " <>
              "learned, so one spike does not make the normal range wider."
        },
        %{
          id: "expected",
          term: "Expected range",
          short: "The values the Engine thought were normal at that moment.",
          long:
            "Expected is the lower and upper edge of the normal band. A value inside the band " <>
              "is fine. It is the score formula run backwards: the band ends where the score " <>
              "would reach the alert threshold. On the chart it is the green band."
        },
        %{
          id: "observed",
          term: "Observed",
          short: "The value that was actually seen.",
          long:
            "For a value Anomaly, the value that broke the range. For a level shift, the new " <>
              "level. For a missing Anomaly there is no value, so it is empty."
        }
      ]
    },
    %{
      title: "Anomaly state",
      entries: [
        %{
          id: "state",
          term: "State",
          short: "Is the Anomaly still going on (open) or over (ended)?",
          long: "State is open until the Series has been calm again. Then it is ended."
        },
        %{
          id: "state-open",
          term: "open",
          short: "Still happening. The Series has not been calm yet.",
          long:
            "An open Anomaly has no end time. It stays open until the Series is calm again for " <>
              "3 values in a row, or for 5 minutes. A missing Anomaly ends when a value arrives."
        },
        %{
          id: "state-ended",
          term: "ended",
          short: "Over. The Series is back to normal and the Anomaly has an end time.",
          long:
            "Ended Anomalies stay in the list for a while, then drop out of it. " <>
              "They are kept in the database for 90 days."
        },
        %{
          id: "learning",
          term: "(learning)",
          short: "The Series was still new. Its Anomaly was stored but sent no alert.",
          long:
            "A new Series needs time to learn what normal is. It learns for 24 hours, or for two " <>
              "full seasonal cycles when it has a seasonal pattern. Anomalies found in that time " <>
              "are marked (learning). They are kept and shown, but they send no alert and are not " <>
              "matched with other Series. A drift Anomaly is never opened while learning."
        },
        %{
          id: "stored-status",
          term: "Stored status",
          short: "How the database labels the Anomaly: open or resolved.",
          long:
            "Stored status is the same as State, as the database sees it. " <>
              "open means no end time. resolved means it ended."
        }
      ]
    },
    %{
      title: "Anomaly kind",
      entries: [
        %{
          id: "kind",
          term: "Kind",
          short: "What went wrong: value, level_shift, drift or missing.",
          long: "Kind says what sort of change the Engine saw. The four kinds are below."
        },
        %{
          id: "kind-value",
          term: "value",
          short: "The value left the expected range and stayed out.",
          long:
            "The usual kind. The value was outside the normal band, and it stayed outside for " <>
              "3 values in a row or for 5 minutes. A Series that never goes below zero " <>
              "(most counts) only counts values that are too high."
        },
        %{
          id: "kind-level_shift",
          term: "level_shift",
          short: "The normal level moved to a new place and stayed there.",
          long:
            "Not a spike. The whole Series moved up or down, for example from 97 to 98, " <>
              "and it stayed there. The Engine sees it by adding up small steps in one direction " <>
              "(a method called CUSUM). It needs about 32 values first, and the new level " <>
              "must hold. When it confirms a shift, it throws the old Baseline away and builds a " <>
              "new one from the values after the change. An open value Anomaly turns into " <>
              "the level shift. Seasonal Series need a larger and longer shift, because they " <>
              "move on their own."
        },
        %{
          id: "kind-drift",
          term: "drift",
          short: "A slow change over a long time. Recent values differ from the long past.",
          long:
            "Drift compares recent values with a long-term picture of the same Series " <>
              "(the last 4096 values). When they differ by more than 3, a drift Anomaly opens. " <>
              "It ends when the gap shrinks again. It is slower and quieter than a level shift."
        },
        %{
          id: "kind-missing",
          term: "missing",
          short: "The Series stopped sending values.",
          long:
            "The Engine learns how often a Series reports. If nothing comes for 3 times that " <>
              "gap, it opens a missing Anomaly. It ends when the next value arrives. " <>
              "See metric_silent and target_down for the cause."
        }
      ]
    },
    %{
      title: "Classification",
      entries: [
        %{
          id: "class-metric_silent",
          term: "metric_silent",
          short: "A missing Anomaly: the sender stopped pushing values.",
          long:
            "The sender did not post for a long time. Autoangel never scrapes, so this is " <>
              "the normal kind of missing. Often it is a late probe, and it ends within " <>
              "minutes. Many of them on one Series mean that the probe skips posts."
        },
        %{
          id: "class-target_down",
          term: "target_down",
          short: "A missing Anomaly where the Engine itself tried to read the source and failed.",
          long:
            "Only used for a source that the Engine polls on its own. The poll failed, " <>
              "so the source is down. Autoangel's own rule is push only, so you should rarely see this."
        }
      ]
    },
    %{
      title: "Score and baseline type",
      entries: [
        %{
          id: "score",
          term: "anomaly score",
          short: "How odd the value is, from 0 (normal) to 100 (very odd).",
          long:
            "First the Engine measures the distance of the value from the Baseline middle, in " <>
              "units of the usual spread: z = |value - middle| / spread. " <>
              "Then score = 100 * (1 - 2^(-z/3)). So z of 3 scores 50, z of 6 scores 75, " <>
              "z of 9 scores 87.5. The score never reaches 100. " <>
              "A value counts as odd when its score is at least 100 - 25 * sensitivity. " <>
              "At the default sensitivity of 1 that is 75. The score on an Anomaly is " <>
              "the score of the value that opened it."
        },
        %{
          id: "sensitivity",
          term: "Sensitivity",
          short: "How easily a Series raises alerts. \"this is normal\" lowers it.",
          long:
            "A number that moves the threshold. A higher sensitivity alerts on smaller " <>
              "deviations. The button \"this is normal\" cuts a Series' sensitivity by half, down to " <>
              "a quarter at the lowest. \"mute\" turns alerts for the Series off."
        },
        %{
          id: "baseline-robust",
          term: "robust",
          short: "Plain Baseline: the median of the last 256 values.",
          long:
            "The middle is the median of the last 256 values. The spread is the median " <>
              "absolute deviation (MAD), which a few big outliers cannot distort. " <>
              "Used for Series with no daily or weekly pattern."
        },
        %{
          id: "baseline-seasonal",
          term: "seasonal_daily / seasonal_weekly / seasonal_period",
          short: "Baseline per hour of the day or week, for Series with a repeating pattern.",
          long:
            "The Engine checks every 6 hours whether a Series repeats a pattern. If so, it keeps " <>
              "a separate normal for each hour of the day (seasonal_daily), of the week " <>
              "(seasonal_weekly), or of another period (seasonal_period). " <>
              "Then 3 pm Monday is compared to other Mondays at 3 pm, not to 3 am. " <>
              "The spread is never smaller than the recent short-term noise."
        }
      ]
    },
    %{
      title: "Correlation",
      entries: [
        %{
          id: "candidates",
          term: "Candidates",
          short: "Other Series that were odd around the same time. Possible causes or effects.",
          long:
            "When an Anomaly opens, the Engine looks at every other Series that had an Anomaly " <>
              "within 10 minutes. Each one is a Candidate. They are ranked: 1 is the " <>
              "strongest. The rank mixes five things: how close in time, whether it came " <>
              "before (a cause comes first), how big the score was, shared labels " <>
              "(host, job, service), and whether the pair has happened together before. " <>
              "A Candidate is a hint, not proof."
        },
        %{
          id: "weak",
          term: "weak evidence",
          short: "A Candidate with little support. Treat it as noise.",
          long:
            "When more than 20 Candidates match, a Candidate that has been seen together with " <>
              "this Series fewer than 2 times is marked weak. A big crowd of Series " <>
              "going odd at once is usually a shared outage, and it explains little about one pair."
        }
      ]
    },
    %{
      title: "Series status",
      entries: [
        %{
          id: "status-learning",
          term: "learning",
          short: "New Series. It is still learning what normal is.",
          long: "See (learning) above. No alerts are sent in this time."
        },
        %{
          id: "status-healthy",
          term: "healthy",
          short: "Reporting, and no open Anomaly.",
          long: "Values arrive and they are in the normal range."
        },
        %{
          id: "status-anomalous",
          term: "anomalous",
          short: "Reporting, and an Anomaly is open.",
          long: "At least one Anomaly on this Series is still open."
        },
        %{
          id: "status-silent",
          term: "silent",
          short: "The values stopped coming.",
          long: "A missing Anomaly is open. The Graphs list shows it as \"no data\"."
        },
        %{
          id: "kind-gauge-counter",
          term: "gauge / counter",
          short: "A gauge is a level (temperature). A counter only grows (requests served).",
          long:
            "The Series kind. A gauge is judged by its value. A counter is judged by its " <>
              "rate of growth per second, which is also what the chart draws."
        }
      ]
    },
    %{
      title: "Buttons",
      entries: [
        %{
          id: "mute",
          term: "mute",
          short: "Stops alerts for this Series. Data is still kept and drawn.",
          long: "Use it for a Series that is noisy and you do not care about."
        },
        %{
          id: "this-is-normal",
          term: "this is normal",
          short: "Tells the Engine the odd value was fine. The Series alerts less.",
          long:
            "Halves the Series' sensitivity, down to a quarter at most. It never makes " <>
              "a Series alert more."
        }
      ]
    }
  ]

  @entries @sections |> Enum.flat_map(& &1.entries) |> Map.new(&{&1.id, &1})

  @doc "All sections, in reading order."
  @spec sections() :: [section()]
  def sections, do: @sections

  @doc "One entry by id, or `nil`."
  @spec entry(String.t()) :: entry() | nil
  def entry(id), do: Map.get(@entries, id)

  @doc "The short text for a hover tip. Raises on an unknown id, so a typo fails a test."
  @spec short!(String.t()) :: String.t()
  def short!(id), do: Map.fetch!(@entries, id).short

  @doc "The glossary id of a value in the Kind column, or `nil` if unknown."
  @spec kind_id(term()) :: String.t() | nil
  def kind_id(kind) do
    id = "kind-#{kind}"
    if Map.has_key?(@entries, id), do: id
  end

  @doc "The glossary id of a classification, or `nil`."
  @spec class_id(term()) :: String.t() | nil
  def class_id(class) do
    id = "class-#{class}"
    if Map.has_key?(@entries, id), do: id
  end

  @doc "The glossary id of a Baseline type, or `nil`."
  @spec baseline_id(term()) :: String.t() | nil
  def baseline_id("robust"), do: "baseline-robust"
  def baseline_id("seasonal_" <> _), do: "baseline-seasonal"
  def baseline_id(_), do: nil
end

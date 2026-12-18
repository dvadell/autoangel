defmodule Autoangel.Ingest.LegacyMetric do
  @moduledoc """
  Validates the body of `POST /api/v1/metric`, the Angelweb probe format.

  Fields (all JSON):

    * `short_name` (required): a string. It becomes the Series name. As in
      Angelweb, characters outside `[a-zA-Z0-9_]` are dropped (so "backup time-s"
      is `backuptimes`). A name left empty is invalid. A leading digit gets a `_`
      in front, because a metric name cannot start with one.
    * `graph_value` (required): a number, or a string holding one. Angelweb took
      whole numbers only; decimals are accepted here too.
    * `type` (optional, default `"g"`): `"g"` for a gauge or `"c"` for a counter.
    * `reporter` (optional): becomes the label `reporter`.
    * `units`, `graph_type` (strings) and `min_value`, `max_value` (numbers): the
      graph's own data. Only the ones given are returned in the meta map.
    * `message`: accepted and ignored.

  Errors are a map of field name to a list of messages, with Angelweb's wording,
  so a client that reads Angelweb's 400 body reads this one. The Sample has no
  timestamp: the Engine stamps it on receipt, as Angelweb did.
  """

  alias Autoangel.Exposition.Sample

  @max_float 1.797_693_134_862_315_7e308

  @type errors :: %{optional(String.t()) => [String.t()]}

  @spec parse(binary()) ::
          {:ok, Sample.t(), map()} | {:error, :not_a_json_object | errors()}
  def parse(body) when is_binary(body) do
    case JSON.decode(body) do
      {:ok, %{} = object} when not is_struct(object) -> from_object(object)
      _ -> {:error, :not_a_json_object}
    end
  end

  @spec from_object(map()) :: {:ok, Sample.t(), map()} | {:error, errors()}
  def from_object(object) do
    name = short_name(Map.get(object, "short_name"))
    value = graph_value(Map.get(object, "graph_value"))
    kind = type(Map.get(object, "type"))
    reporter = text(Map.get(object, "reporter"))
    units = text(Map.get(object, "units"))
    graph_type = text(Map.get(object, "graph_type"))
    min_value = limit(Map.get(object, "min_value"))
    max_value = limit(Map.get(object, "max_value"))

    errors =
      %{}
      |> add_error("short_name", name)
      |> add_error("graph_value", value)
      |> add_error("type", kind)
      |> add_error("reporter", reporter)
      |> add_error("units", units)
      |> add_error("graph_type", graph_type)
      |> add_error("min_value", min_value)
      |> add_error("max_value", max_value)

    if map_size(errors) == 0 do
      {:ok, name} = name
      {:ok, value} = value
      {:ok, kind} = kind
      {:ok, reporter} = reporter
      sample_name = sanitize(name)

      given = [units: units, graph_type: graph_type, min_value: min_value, max_value: max_value]

      meta =
        for {key, {:ok, present}} <- given, not is_nil(present), into: %{name: sample_name} do
          {key, present}
        end

      sample = %Sample{
        name: sample_name,
        labels: if(reporter, do: %{"reporter" => reporter}, else: %{}),
        value: value,
        type_hint: if(kind == "c", do: :counter, else: :gauge)
      }

      {:ok, sample, meta}
    else
      {:error, errors}
    end
  end

  defp add_error(errors, field, {:error, message}), do: Map.put(errors, field, [message])
  defp add_error(errors, _field, {:ok, _value}), do: errors

  defp short_name(nil), do: {:error, "can't be blank"}

  defp short_name(value) when is_binary(value) do
    cond do
      String.trim(value) == "" -> {:error, "can't be blank"}
      sanitize(value) == "_" -> {:error, "is invalid"}
      true -> {:ok, value}
    end
  end

  defp short_name(_value), do: {:error, "is invalid"}

  defp graph_value(nil), do: {:error, "can't be blank"}
  defp graph_value(value) when is_float(value), do: {:ok, value}
  defp graph_value(value) when is_integer(value), do: integer_value(value)

  defp graph_value(value) when is_binary(value) do
    case String.trim(value) do
      "" -> {:error, "can't be blank"}
      text -> parse_number(text)
    end
  end

  defp graph_value(_value), do: {:error, "is invalid"}

  defp parse_number(text) do
    case Integer.parse(text) do
      {int, ""} ->
        integer_value(int)

      _ ->
        case Float.parse(text) do
          {float, ""} -> {:ok, float}
          _ -> {:error, "is invalid"}
        end
    end
  end

  defp integer_value(int) do
    if abs(int) <= @max_float, do: {:ok, int * 1.0}, else: {:error, "is invalid"}
  rescue
    ArithmeticError -> {:error, "is invalid"}
  end

  defp type(nil), do: {:ok, "g"}
  defp type(value) when value in ["g", "c"], do: {:ok, value}
  defp type(value) when is_binary(value), do: {:error, "must be 'g' or 'c'"}
  defp type(_value), do: {:error, "is invalid"}

  defp text(nil), do: {:ok, nil}

  defp text(value) when is_binary(value),
    do: if(String.trim(value) == "", do: {:ok, nil}, else: {:ok, value})

  defp text(_value), do: {:error, "is invalid"}

  defp limit(nil), do: {:ok, nil}
  defp limit(value) when is_number(value), do: integer_or_float(value)

  defp limit(value) when is_binary(value) do
    case String.trim(value) do
      "" -> {:ok, nil}
      text -> parse_number(text)
    end
  end

  defp limit(_value), do: {:error, "is invalid"}

  defp integer_or_float(value) when is_float(value), do: {:ok, value}
  defp integer_or_float(value), do: integer_value(value)

  # Angelweb dropped every character outside [a-zA-Z0-9_]. A result of "_" alone
  # means the name had nothing left.
  defp sanitize(name) do
    name = String.replace(name, ~r/[^a-zA-Z0-9_]/, "")

    cond do
      name == "" -> "_"
      String.match?(name, ~r/\A[0-9]/) -> "_" <> name
      true -> name
    end
  end
end

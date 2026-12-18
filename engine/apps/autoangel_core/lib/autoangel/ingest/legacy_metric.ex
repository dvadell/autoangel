defmodule Autoangel.Ingest.LegacyMetric do
  @moduledoc """
  Validates the body of `POST /api/v1/metric`, the Angelweb probe format.

  Fields (all JSON):

    * `short_name` (required): a string. It becomes the Series name; characters
      outside `[a-zA-Z0-9_:]` become `_`, and a leading digit gets a `_` in front.
    * `graph_value` (required): a number, or a string holding one. Angelweb took
      whole numbers only; decimals are accepted here too.
    * `type` (optional, default `"g"`): `"g"` for a gauge or `"c"` for a counter.
    * `reporter` (optional): becomes the label `reporter`.
    * `units`, `message`, `min_value`, `max_value`, `graph_type`: accepted and
      ignored here.

  Errors are a map of field name to a list of messages, with Angelweb's wording,
  so a client that reads Angelweb's 400 body reads this one. The Sample has no
  timestamp: the Engine stamps it on receipt, as Angelweb did.
  """

  alias Autoangel.Exposition.Sample

  @max_float 1.797_693_134_862_315_7e308

  @type errors :: %{optional(String.t()) => [String.t()]}

  @spec parse(binary()) :: {:ok, Sample.t()} | {:error, :not_a_json_object | errors()}
  def parse(body) when is_binary(body) do
    case JSON.decode(body) do
      {:ok, %{} = object} when not is_struct(object) -> from_object(object)
      _ -> {:error, :not_a_json_object}
    end
  end

  @spec from_object(map()) :: {:ok, Sample.t()} | {:error, errors()}
  def from_object(object) do
    name = short_name(Map.get(object, "short_name"))
    value = graph_value(Map.get(object, "graph_value"))
    kind = type(Map.get(object, "type"))
    reporter = text(Map.get(object, "reporter"))

    errors =
      %{}
      |> add_error("short_name", name)
      |> add_error("graph_value", value)
      |> add_error("type", kind)
      |> add_error("reporter", reporter)

    if map_size(errors) == 0 do
      {:ok, name} = name
      {:ok, value} = value
      {:ok, kind} = kind
      {:ok, reporter} = reporter

      {:ok,
       %Sample{
         name: sanitize(name),
         labels: if(reporter, do: %{"reporter" => reporter}, else: %{}),
         value: value,
         type_hint: if(kind == "c", do: :counter, else: :gauge)
       }}
    else
      {:error, errors}
    end
  end

  defp add_error(errors, field, {:error, message}), do: Map.put(errors, field, [message])
  defp add_error(errors, _field, {:ok, _value}), do: errors

  defp short_name(nil), do: {:error, "can't be blank"}

  defp short_name(value) when is_binary(value) do
    if String.trim(value) == "", do: {:error, "can't be blank"}, else: {:ok, value}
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

  defp sanitize(name) do
    name = String.replace(name, ~r/[^a-zA-Z0-9_:]/, "_")
    if String.match?(name, ~r/\A[0-9]/), do: "_" <> name, else: name
  end
end

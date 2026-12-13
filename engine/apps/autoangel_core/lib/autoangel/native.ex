defmodule Autoangel.Native do
  @moduledoc """
  Rust functions in `engine/native/autoangel_nif`, loaded as a NIF.

  `detect_periods/1` runs the `augurs` periodogram. If the library cannot be
  loaded, the call raises and the caller uses its fallback (see
  `Autoangel.Detect.Seasonality`).
  """

  use Rustler,
    otp_app: :autoangel_core,
    crate: "autoangel_nif",
    path: "../../native/autoangel_nif"

  @doc """
  The periods, in samples, of `values` (floats), strongest first. The
  periodogram works in whole frequency bins, so a period can be off by a sample
  or two.
  """
  @spec detect_periods([float()]) :: [non_neg_integer()]
  def detect_periods(_values), do: :erlang.nif_error(:nif_not_loaded)
end

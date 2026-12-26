defmodule Nplusone.Error do
  @moduledoc "Raised in `:raise` mode and by `Nplusone.assert_no_n_plus_one/2`."

  defexception detections: []

  @impl true
  def message(%{detections: detections}),
    do: Enum.map_join(detections, "\n\n", &Nplusone.Detection.format/1)
end

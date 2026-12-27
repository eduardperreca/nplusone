if Code.ensure_loaded?(Phoenix.LiveDashboard.PageBuilder) do
  defmodule Nplusone.DashboardPage do
    @moduledoc """
    A [Phoenix LiveDashboard](https://hex.pm/packages/phoenix_live_dashboard)
    page that lists the last 100 N+1 queries.

        # lib/my_app_web/router.ex
        live_dashboard "/dashboard", additional_pages: [nplusone: Nplusone.DashboardPage]

        # config/dev.exs
        config :nplusone, attach: [event_prefix: [:my_app, :repo], dashboard: true]

    Detections are kept only when nplusone is attached with `dashboard: true`,
    in memory, on the node that saw them. The page reads them from the node
    selected in the dashboard. They are kept in addition to the `:mode`
    report, not instead of it.
    """

    use Phoenix.LiveDashboard.PageBuilder

    alias Nplusone.{Detection, Store}

    @title "N+1 queries"

    # The page is enabled on the selected node when nplusone runs there.
    @impl true
    def init(opts), do: {:ok, opts, process: Store}

    @impl true
    def menu_link(_session, capabilities) do
      if Store in capabilities.processes,
        do: {:ok, @title},
        else: {:disabled, @title}
    end

    @impl true
    def render(assigns) do
      ~H"""
      <button class="btn btn-secondary float-right" phx-click="clear">Clear</button>
      <.live_table
        id="nplusone-table"
        dom_id="nplusone-table"
        page={@page}
        title="N+1 queries"
        hint="Recorded when Nplusone.attach/1 is given dashboard: true. Keeps the last 100."
        row_fetcher={&fetch/2}
        rows_name="queries"
        limit={false}
      >
        <:col field={:time} sortable={:desc} />
        <:col field={:scope} />
        <:col field={:site} header="Call site" />
        <:col field={:query} header="SQL" />
        <:col field={:count} text_align="right" sortable={:desc} />
        <:col field={:hint} />
      </.live_table>
      """
    end

    @impl true
    def handle_event("clear", _params, socket) do
      :ok = :erpc.call(socket.assigns.page.node, Store, :clear_recent, [])
      # Changing the page makes the table fetch its rows again, as the
      # dashboard's refresh timer does.
      {:noreply, update(socket, :page, &%{&1 | tick: &1.tick + 1})}
    end

    defp fetch(%{search: search, sort_by: sort_by, sort_dir: sort_dir}, node) do
      rows =
        for {detection, time} <- :erpc.call(node, Store, :recent, []),
            row = row(detection, time),
            is_nil(search) or Enum.any?([row.scope, row.site, row.query], &(&1 =~ search)),
            do: row

      {Enum.sort_by(rows, &Map.fetch!(&1, sort_by), sort_dir), length(rows)}
    end

    defp row(detection, time) do
      %{
        time: Calendar.strftime(time, "%Y-%m-%d %H:%M:%S"),
        scope: detection.scope || "",
        site: Detection.site(detection.call_site),
        query: detection.query,
        count: detection.count,
        hint: String.replace_prefix(Detection.hint(detection), "hint: ", "")
      }
    end
  end
end

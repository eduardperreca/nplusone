defmodule Nplusone.Store do
  @moduledoc false
  # Owns four public ETS tables:
  #
  #   * Nplusone.Calls holds queries made by processes spawned inside a scope
  #     (Task, Task.async_stream, ...). Those processes cannot write to the
  #     scope owner's process dictionary, so they count here, and the owner
  #     collects its rows when the scope ends. Rows are
  #     {{scope_ref, group_key, params_hash}, count, owner_pid, source}.
  #   * Nplusone.Seen keeps every detection while Nplusone.ExUnit is on, for
  #     the end-of-suite summary.
  #   * Nplusone.Modules caches whether a module counts as application code,
  #     because :application.get_application/1 walks every loaded app.
  #   * Nplusone.Recent keeps the last detections for Nplusone.DashboardPage,
  #     written only when attached with dashboard: true.
  #
  # A row can outlive its scope if a spawned process writes after the scope
  # ended, or if the owner was killed. A sweep removes those every 30 seconds.

  use GenServer

  @calls Nplusone.Calls
  @modules Nplusone.Modules
  @recent Nplusone.Recent
  # ponytail: fixed size; make it an option if 100 turns out too few.
  @max_recent 100
  @owner {Nplusone, :owner}
  @max_rows 100_000
  @sweep_every 30_000

  # Frames from these apps are never the call site.
  @infra_apps [
    :elixir,
    :stdlib,
    :kernel,
    :telemetry,
    :ecto,
    :ecto_sql,
    :db_connection,
    :postgrex,
    :myxql,
    :tds,
    :ecto_sqlite3,
    :exqlite
  ]

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    :ets.new(@calls, [:ordered_set, :public, :named_table, write_concurrency: true])
    :ets.new(@modules, [:set, :public, :named_table, read_concurrency: true])
    :ets.new(Nplusone.Seen, [:duplicate_bag, :public, :named_table, write_concurrency: true])
    :ets.new(@recent, [:set, :public, :named_table, write_concurrency: true])
    Process.send_after(self(), :sweep, @sweep_every)
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    sweep()
    Process.send_after(self(), :sweep, @sweep_every)
    {:noreply, state}
  end

  @doc "Deletes rows whose scope is no longer open."
  def sweep do
    for {{ref, _, _} = key, owner} <-
          :ets.select(@calls, [{{:"$1", :_, :"$2", :_}, [], [{{:"$1", :"$2"}}]}]),
        not List.keymember?(refs(owner), ref, 0),
        do: :ets.delete(@calls, key)

    :ok
  end

  ## Open scopes as {ref, kind}, kept in the owner's process dictionary so
  ## spawned processes can find them with process_info/2. A list, because
  ## scope/2 can open a scope inside another one.

  def push(ref, kind), do: Process.put(@owner, [{ref, kind} | Process.get(@owner, [])])

  def pop do
    case Process.get(@owner, []) do
      [_] -> Process.delete(@owner)
      [_ | rest] -> Process.put(@owner, rest)
      [] -> nil
    end
  end

  @doc """
  The innermost open scope of the first of `pids` (nearest first) that has
  one, as `{pid, ref, kind}`. `ref` is `:unsampled` when that scope is not
  checked.
  """
  def find(pids) do
    Enum.find_value(pids, fn pid ->
      case refs(pid) do
        [{ref, kind} | _] -> {pid, ref, kind}
        [] -> nil
      end
    end)
  end

  defp refs(pid) when is_pid(pid) and node(pid) == node() do
    case :erlang.process_info(pid, {:dictionary, @owner}) do
      {_, refs} when is_list(refs) -> refs
      _ -> []
    end
  rescue
    # {:dictionary, key} needs OTP 26.2. Older releases raise badarg.
    ArgumentError -> []
  end

  defp refs(_pid), do: []

  ## Queries from spawned processes

  def record({owner, ref}, key, params, source) do
    if :ets.info(@calls, :size) < @max_rows do
      row = {ref, key, params}
      :ets.update_counter(@calls, row, {2, 1}, {row, 0, owner, source})
    end

    :ok
  end

  @doc "Removes and returns `{group_key, params_hash, count, source}` for a scope."
  def take(ref) do
    rows =
      :ets.select(@calls, [
        {{{ref, :"$1", :"$2"}, :"$3", :_, :"$4"}, [], [{{:"$1", :"$2", :"$3", :"$4"}}]}
      ])

    :ets.select_delete(@calls, [{{{ref, :_, :_}, :_, :_, :_}, [], [true]}])
    rows
  end

  ## Recent detections, for the dashboard page

  # A ring of @max_recent slots: {slot, sequence, detection, time}, plus a
  # {:next, sequence} counter row.
  def remember(detections) do
    time = DateTime.utc_now()

    for d <- detections do
      n = :ets.update_counter(@recent, :next, 1, {:next, 0})
      :ets.insert(@recent, {rem(n, @max_recent), n, d, time})
    end

    :ok
  end

  @doc "The remembered detections as `{detection, time}`, newest first."
  def recent do
    @recent
    |> :ets.match_object({:_, :_, :_, :_})
    |> Enum.sort_by(&elem(&1, 1), :desc)
    |> Enum.map(fn {_slot, _n, d, time} -> {d, time} end)
  end

  def clear_recent do
    :ets.delete_all_objects(@recent)
    :ok
  end

  ## Module cache

  def app_module?(module) do
    case :ets.lookup(@modules, module) do
      [{_, result}] ->
        result

      [] ->
        result = app_module_uncached?(module)
        :ets.insert(@modules, {module, result})
        result
    end
  end

  defp app_module_uncached?(module) do
    String.starts_with?(Atom.to_string(module), "Elixir.") and
      case :application.get_application(module) do
        {:ok, app} -> app not in @infra_apps
        :undefined -> true
      end
  end
end

defmodule Nplusone do
  @moduledoc """
  Detects N+1 queries in Ecto.

  Nplusone listens to the repo's `[..., :query]` telemetry event and counts
  queries per process inside a scope: a Plug request (`Nplusone.Plug`), a
  LiveView callback, an Oban job, or a block passed to `scope/2`. When the
  same SELECT runs `:threshold` times or more in one scope with different
  parameters, it is reported. Queries outside a scope are ignored.

  ## Options

  Given to `attach/1`. All but `:event_prefix` and `:scopes` can also be
  given to `scope/2`, `assert_no_n_plus_one/2` and `Nplusone.Plug`.

    * `:event_prefix` (required) - the repo's telemetry prefix, for example
      `[:my_app, :repo]`. Pass a list of prefixes to watch several repos.
    * `:threshold` - how many runs of one query in one scope count as an
      N+1. Default `3`.
    * `:mode` - `:log` (default) logs a warning, `:raise` raises
      `Nplusone.Error`, a one-argument function receives each
      `Nplusone.Detection`.
    * `:sample_rate` - fraction of scopes to check, from `0.0` to `1.0`.
      Default `1.0`.
    * `:allow` - list of things to never report. A string or regex is
      matched against the SQL; a module, `{module, function}` or
      `{module, function, arity}` is matched against the call site.
    * `:scopes` - telemetry-driven scopes to enable. Default
      `[:live_view, :oban]`. Attaching to events of a library you don't
      use costs nothing.
  """

  require Logger

  alias Nplusone.Detection

  @state {__MODULE__, :scope}
  @config {__MODULE__, :config}

  @max_groups 1000

  @defaults [threshold: 3, mode: :log, sample_rate: 1.0, allow: []]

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

  @span_prefixes %{
    live_view: [
      [:phoenix, :live_view, :mount],
      [:phoenix, :live_view, :handle_params],
      [:phoenix, :live_view, :handle_event],
      [:phoenix, :live_component, :update],
      [:phoenix, :live_component, :handle_event]
    ],
    oban: [[:oban, :job]]
  }

  @doc """
  Attaches the telemetry handlers. Call it once, for example in your
  `Application.start/2`. Calling it again replaces the previous setup.

      Nplusone.attach(event_prefix: [:my_app, :repo])
  """
  @spec attach(keyword()) :: :ok
  def attach(opts) do
    opts =
      check!(Keyword.validate!(opts, [:event_prefix, scopes: [:live_view, :oban]] ++ @defaults))

    {prefix, opts} = Keyword.pop(opts, :event_prefix)
    {scopes, opts} = Keyword.pop(opts, :scopes)
    prefix || raise ArgumentError, "the :event_prefix option is required"

    prefixes = if match?([[_ | _] | _], prefix), do: prefix, else: [prefix]
    query_events = Enum.map(prefixes, &(&1 ++ [:query]))

    span_events =
      for scope <- scopes,
          prefix <- Map.fetch!(@span_prefixes, scope),
          suffix <- [:start, :stop, :exception],
          do: prefix ++ [suffix]

    detach()
    :persistent_term.put(@config, opts)

    :ok =
      :telemetry.attach_many({__MODULE__, :query}, query_events, &__MODULE__.handle_query/4, nil)

    :ok = :telemetry.attach_many({__MODULE__, :span}, span_events, &__MODULE__.handle_span/4, nil)
  end

  @doc "Removes the telemetry handlers attached by `attach/1`."
  @spec detach() :: :ok
  def detach do
    :telemetry.detach({__MODULE__, :query})
    :telemetry.detach({__MODULE__, :span})
    :persistent_term.erase(@config)
    :ok
  end

  @doc """
  Runs `fun` as one scope and reports N+1 queries when it returns.

  Takes the options listed in the module docs, plus `:label`, a string shown
  in the report. Inside another scope it still runs as its own scope, and its
  queries are not counted in the outer one.

      Nplusone.scope(fn -> MyApp.Reports.build(id) end, label: "monthly report")
  """
  @spec scope((-> result), keyword()) :: result when result: var
  def scope(fun, opts \\ []) when is_function(fun, 0) do
    opts = validate_scope_opts!(opts)
    outer = Process.delete(@state)

    try do
      start(:explicit, opts[:label], opts)
      fun.()
    catch
      kind, reason ->
        Process.delete(@state)
        :erlang.raise(kind, reason, __STACKTRACE__)
    else
      result ->
        state = Process.delete(@state)
        if state && state.sampled, do: report(state)
        result
    after
      if outer, do: Process.put(@state, outer)
    end
  end

  @doc """
  Runs `fun` and raises `Nplusone.Error` if it ran an N+1 query.
  Returns what `fun` returns. For use in tests.

      test "index has no N+1", %{conn: conn} do
        Nplusone.assert_no_n_plus_one(fn -> get(conn, ~p"/posts") end)
      end
  """
  @spec assert_no_n_plus_one((-> result), keyword()) :: result when result: var
  def assert_no_n_plus_one(fun, opts \\ []) do
    scope(fun, Keyword.merge([mode: :raise, sample_rate: 1.0], opts))
  end

  @doc false
  def start(kind, label, opts) do
    case Process.get(@state) do
      # A :plug scope left open means a previous request on this process
      # raised before sending a response. Start over.
      %{kind: outer} = state when not (outer == :plug and kind == :plug) ->
        Process.put(@state, %{state | depth: state.depth + 1})

      _ ->
        case :persistent_term.get(@config, nil) do
          # Without attach/1 the Plug does nothing, so it can stay in the
          # endpoint in every environment.
          nil when kind != :explicit ->
            Process.delete(@state)

          nil ->
            raise ArgumentError, "Nplusone is not attached, call Nplusone.attach/1 first"

          config ->
            opts = Keyword.merge(config, opts)

            Process.put(@state, %{
              kind: kind,
              label: label,
              opts: opts,
              depth: 0,
              sampled: sampled?(opts[:sample_rate]),
              groups: %{}
            })
        end
    end

    :ok
  end

  @doc false
  def validate_scope_opts!(opts) do
    check!(Keyword.validate!(opts, [:threshold, :mode, :sample_rate, :allow, :label]))
  end

  defp check!(opts) do
    for {key, value} <- opts, not valid?(key, value) do
      raise ArgumentError, "invalid value for #{inspect(key)}: #{inspect(value)}"
    end

    opts
  end

  defp valid?(:event_prefix, value), do: is_list(value) and value != []

  defp valid?(:scopes, value),
    do: is_list(value) and Enum.all?(value, &is_map_key(@span_prefixes, &1))

  defp valid?(:threshold, value), do: is_integer(value) and value >= 2
  defp valid?(:mode, value), do: value in [:log, :raise] or is_function(value, 1)
  defp valid?(:sample_rate, value), do: is_number(value) and value >= 0 and value <= 1
  defp valid?(:allow, value), do: is_list(value)
  defp valid?(:label, value), do: is_nil(value) or is_binary(value)

  # Calling :rand seeds or advances the caller's own :rand state, which can
  # change the results of code that seeds it, so only call it when sampling.
  defp sampled?(rate) when rate >= 1, do: true
  defp sampled?(rate), do: :rand.uniform() < rate

  @doc false
  def finish do
    case Process.get(@state) do
      nil ->
        :ok

      %{depth: depth} = state when depth > 0 ->
        Process.put(@state, %{state | depth: depth - 1})
        :ok

      state ->
        Process.delete(@state)
        if state.sampled, do: report(state), else: :ok
    end
  end

  @doc false
  def handle_query(_event, _measurements, metadata, _config) do
    with %{sampled: true} = state <- Process.get(@state),
         sql when is_binary(sql) <- metadata[:query],
         true <- String.starts_with?(sql, ["SELECT", "WITH"]) do
      repo = metadata[:repo]
      key = {repo, sql, call_site(metadata[:stacktrace], repo)}
      params = :erlang.phash2(metadata[:params])

      group =
        case state.groups do
          %{^key => group} ->
            %{group | count: group.count + 1, varied: group.varied or group.params != params}

          # Queries with values written into the SQL are all different, so a
          # long job could grow this map without bound. Stop adding keys.
          groups when map_size(groups) >= @max_groups ->
            nil

          _ ->
            %{count: 1, params: params, varied: false, source: metadata[:source]}
        end

      if group, do: Process.put(@state, %{state | groups: Map.put(state.groups, key, group)})
    end

    :ok
  end

  @doc false
  def handle_span(event, _measurements, metadata, _config) do
    case List.last(event) do
      :start -> start(:telemetry, span_label(event, metadata), [])
      _ -> finish()
    end
  end

  defp span_label([:oban | _], metadata),
    do: "Oban job #{get_in(metadata, [:job, Access.key(:worker)])}"

  defp span_label([:phoenix, kind, callback, _], metadata) do
    module =
      if kind == :live_view,
        do: metadata[:socket] && metadata.socket.view,
        else: metadata[:component]

    event = if metadata[:event], do: " #{inspect(metadata.event)}", else: ""
    "#{inspect(module)}.#{callback}#{event}"
  end

  # The first frame outside Ecto, the database driver, Elixir itself and the
  # repo module (whose functions are generated by `use Ecto.Repo`).
  defp call_site(stacktrace, repo) when is_list(stacktrace) do
    Enum.find(stacktrace, fn {module, _, _, _} -> module != repo and app_module?(module) end)
  end

  defp call_site(_stacktrace, _repo), do: nil

  defp app_module?(module) do
    String.starts_with?(Atom.to_string(module), "Elixir.") and
      case :application.get_application(module) do
        {:ok, app} -> app not in @infra_apps
        :undefined -> true
      end
  end

  defp report(state) do
    opts = state.opts

    detections =
      for {{repo, sql, call_site}, group} <- state.groups,
          group.varied,
          group.count >= opts[:threshold],
          not allowed?(opts[:allow], sql, call_site) do
        %Detection{
          repo: repo,
          source: group.source,
          query: sql,
          count: group.count,
          call_site: call_site,
          scope: state.label
        }
      end
      |> Enum.sort_by(& &1.count, :desc)

    case opts[:mode] do
      _ when detections == [] ->
        :ok

      # Telemetry detaches a handler that raises, and the exception would not
      # reach the caller anyway, so telemetry-driven scopes log instead.
      :raise when state.kind != :telemetry ->
        raise Nplusone.Error, detections: detections

      fun when is_function(fun, 1) ->
        Enum.each(detections, &run_callback(fun, &1))

      _ ->
        Enum.each(detections, &Logger.warning(Detection.format(&1)))
    end
  end

  # A reporting callback that fails (say, the error tracker is down) must not
  # fail the request or job, nor make telemetry detach the span handler.
  defp run_callback(fun, detection) do
    fun.(detection)
  catch
    kind, reason ->
      Logger.error(
        "Nplusone :mode callback failed: " <> Exception.format(kind, reason, __STACKTRACE__)
      )
  end

  defp allowed?(allow, sql, call_site) do
    Enum.any?(allow, fn
      pattern when is_binary(pattern) -> String.contains?(sql, pattern)
      %Regex{} = regex -> Regex.match?(regex, sql)
      entry -> call_site != nil and site_matches?(entry, enclosing(call_site))
    end)
  end

  defp site_matches?(module, {module, _, _}) when is_atom(module), do: true
  defp site_matches?({module, fun}, {module, name, _}), do: Atom.to_string(fun) == name
  defp site_matches?({module, fun, arity}, {module, name, arity}), do: Atom.to_string(fun) == name
  defp site_matches?(_entry, _site), do: false

  # Anonymous functions show up as :"-index/2-fun-0-"; match them as index/2.
  defp enclosing({module, fun, arity, _location}) do
    case Regex.run(~r/^-(.+?)\/(\d+)-/, Atom.to_string(fun)) do
      [_, name, arity] -> {module, name, String.to_integer(arity)}
      nil -> {module, Atom.to_string(fun), if(is_list(arity), do: length(arity), else: arity)}
    end
  end
end

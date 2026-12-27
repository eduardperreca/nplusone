defmodule Nplusone.ExUnit do
  @moduledoc """
  Prints a summary of every N+1 seen during `mix test`, grouped by call site.

      # test/test_helper.exs
      Nplusone.attach(event_prefix: [:my_app, :repo])
      Nplusone.ExUnit.start()
      ExUnit.start()

  Detections are still reported by the configured `:mode` as they happen; the
  summary is printed once, after the suite. With `:log` mode this lets you
  turn nplusone on in an existing suite and see the whole list without
  failing any test.

  Test names are shown on Elixir 1.19 and later, where ExUnit labels each test
  process.

  ## Baseline

  To turn nplusone on in a suite that already has N+1 queries, and still
  catch new ones, give it a baseline file:

      Nplusone.ExUnit.start(baseline: "test/nplusone_baseline.exs")

  If the file doesn't exist, the run writes every N+1 it saw to it. Commit it.
  After that, the suite fails when it sees an N+1 that is not in the file,
  and lists entries the run didn't see, which can be removed once fixed.
  Entries are the enclosing function and the SQL, not the line, so editing
  code above a query doesn't invalidate them. Delete the file to write it
  again.
  """

  @table Nplusone.Seen

  @doc """
  Records detections and prints the summary when the suite ends.

  Options: `:baseline`, a path, see "Baseline" above.
  """
  @spec start(keyword()) :: :ok
  def start(opts \\ []) do
    opts = Keyword.validate!(opts, [:baseline])
    :persistent_term.put(__MODULE__, true)

    ExUnit.after_suite(fn _result ->
      IO.write(summary())
      if path = opts[:baseline], do: report_baseline(path, baseline(path))
    end)
  end

  @doc false
  # Writes the baseline if it's missing, or compares the run with it.
  def baseline(path) do
    seen =
      @table
      |> :ets.tab2list()
      |> Enum.map(fn {_, d, _} -> baseline_entry(d) end)
      |> Enum.uniq()
      |> Enum.sort()

    if File.exists?(path) do
      {known, _binding} = Code.eval_file(path)
      {:checked, seen -- known, known -- seen}
    else
      term = inspect(seen, limit: :infinity, printable_limit: :infinity)

      File.write!(path, [
        "# N+1 queries known to nplusone. Delete the file to write it again.\n",
        Code.format_string!(term),
        "\n"
      ])

      {:written, seen}
    end
  end

  defp baseline_entry(%{call_site: {_, _, _, _} = site, query: query}) do
    {module, name, arity} = Nplusone.enclosing(site)
    {"#{inspect(module)}.#{name}/#{arity}", query}
  end

  defp baseline_entry(%{query: query}), do: {"unknown", query}

  defp report_baseline(path, {:written, seen}),
    do:
      IO.puts("\nnplusone: wrote #{plural(length(seen), "N+1 query", "N+1 queries")} to #{path}")

  defp report_baseline(path, {:checked, new, gone}) do
    if gone != [] do
      IO.puts("\nnplusone: not seen in this run, remove from #{path} if fixed:")
      Enum.each(gone, &IO.puts("  #{entry(&1)}"))
    end

    if new != [] do
      IO.puts("\nnplusone: #{plural(length(new), "N+1 query", "N+1 queries")} not in #{path}:")
      Enum.each(new, &IO.puts("  #{entry(&1)}"))
      # ExUnit has no way to add a failure after the suite, so change the exit status.
      System.at_exit(fn
        0 -> System.halt(1)
        _failed_already -> :ok
      end)
    end
  end

  defp entry({function, query}), do: "#{function}\n    #{query}"

  @doc false
  def record(detections) do
    test = current_test()
    for d <- detections, do: :ets.insert(@table, {{d.call_site, d.query}, d, test})
    :ok
  end

  @doc "The summary as a string. Empty when there were no N+1 queries."
  @spec summary() :: String.t()
  def summary do
    groups =
      @table
      |> :ets.tab2list()
      |> Enum.group_by(fn {key, _, _} -> key end, fn {_, d, test} -> {d, test} end)
      |> Enum.sort_by(fn {_key, seen} -> -length(seen) end)

    if groups == [],
      do: "",
      else: IO.iodata_to_binary(["\n", header(groups) | Enum.map(groups, &group/1)])
  end

  defp header(groups) do
    tests = groups |> Enum.flat_map(fn {_, seen} -> Enum.map(seen, &elem(&1, 1)) end)
    tests = tests |> Enum.reject(&is_nil/1) |> Enum.uniq() |> length()
    in_tests = if tests > 0, do: " in #{plural(tests, "test")}", else: ""
    "nplusone: #{plural(length(groups), "N+1 query", "N+1 queries")}#{in_tests}\n"
  end

  defp group({{_site, query}, [{first, _} | _] = seen}) do
    max = seen |> Enum.map(fn {d, _} -> d.count end) |> Enum.max()
    tests = seen |> Enum.map(&elem(&1, 1)) |> Enum.reject(&is_nil/1) |> Enum.uniq()
    more = if length(tests) > 5, do: "\n      and #{length(tests) - 5} more", else: ""

    [
      "\n  #{Nplusone.Detection.site(first.call_site)}\n    #{query}\n",
      "    found #{plural(length(seen), "time")}, up to #{max} queries each",
      if(tests == [], do: "", else: ", in:"),
      Enum.map(Enum.take(tests, 5), fn {module, name} -> "\n      #{inspect(module)} #{name}" end),
      more,
      "\n    #{Nplusone.Detection.hint(first)}\n"
    ]
  end

  defp plural(n, one, many \\ nil), do: "#{n} #{if n == 1, do: one, else: many || one <> "s"}"

  # ExUnit labels test processes {module, test_name} since Elixir 1.19. A
  # LiveView or Task finds the test through $callers.
  defp current_test do
    Enum.find_value([self() | Process.get(:"$callers", [])], fn pid ->
      case is_pid(pid) and node(pid) == node() and
             :erlang.process_info(pid, {:dictionary, :"$process_label"}) do
        {_, {module, name}} when is_atom(module) and is_atom(name) -> {module, name}
        _ -> nil
      end
    end)
  end
end

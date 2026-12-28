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

  Each N+1 is listed with the tests it was seen in. On Elixir 1.17 and 1.18,
  one seen in a `setup` block has no test name.

  To keep the summary, for example as a CI artifact, give it a path. The file
  is written on every run, and is empty when there were no N+1 queries:

      Nplusone.ExUnit.start(path: "tmp/nplusone.txt")

  ## Baseline

  To turn nplusone on in a suite that already has N+1 queries, and still
  catch new ones, give it a baseline file:

      Nplusone.ExUnit.start(baseline: "test/nplusone_baseline.exs")

  Write it with a full run of the suite, and commit it:

      NPLUSONE_BASELINE=write mix test

  After that, the suite fails when it sees an N+1 that is not in the file.
  Entries are the enclosing function and the SQL, not the line, so editing
  code above a query doesn't invalidate them. The file is not written when
  tests fail, since a failing test may stop before its queries run.

  Entries the suite no longer sees are listed at the end, without failing it;
  write the file again the same way to drop them. They are not listed when
  tests fail, or when `mix test` was given files or options that leave tests
  out, such as `--only` or `--stale`.
  """

  @table Nplusone.Seen

  @doc """
  Records detections and prints the summary when the suite ends.

  Options:

    * `:path` - also write the summary to this file
    * `:baseline` - path of the baseline file, see "Baseline" above
  """
  @spec start(keyword()) :: :ok
  def start(opts \\ []) do
    opts = Keyword.validate!(opts, [:path, :baseline])
    :persistent_term.put(__MODULE__, true)

    ExUnit.after_suite(&after_suite(&1, opts))
  end

  @doc false
  def after_suite(result, opts) do
    summary = summary()
    IO.write(summary)

    if path = opts[:path] do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, summary)
    end

    if path = opts[:baseline] do
      write? = System.get_env("NPLUSONE_BASELINE") == "write"
      checked = baseline(path, write? and result.failures == 0, write?)
      report_gone(path, checked, result.failures == 0 and full_run?(System.argv()))
      report_baseline(path, checked)
    end
  end

  # ExUnit doesn't say whether mix test was limited to some tests, so look for
  # the arguments that do it. Getting it wrong only affects a printed hint.
  @doc false
  def full_run?(argv) do
    not Enum.any?(
      argv,
      &(&1 =~ ~r{^test/|/test/|_test\.exs|^--(only|exclude|stale|failed|partitions)\b})
    )
  end

  @doc false
  # Writes the baseline, or compares the run with it. Only a full run can
  # write it, so writing is asked for explicitly; a partial run can only
  # find N+1s missing from it, never wrongly drop entries.
  # Returns {:checked, not_in_the_file, no_longer_seen}.
  def baseline(path, write?, asked_to_write? \\ false) do
    seen =
      @table
      |> :ets.tab2list()
      |> Enum.map(fn {_, d, _} -> baseline_entry(d) end)
      |> Enum.uniq()
      |> Enum.sort()

    cond do
      write? -> write_baseline(path, seen)
      asked_to_write? -> :not_written
      File.exists?(path) -> compare(elem(Code.eval_file(path), 0), seen)
      true -> :missing
    end
  end

  defp compare(known, seen), do: {:checked, seen -- known, known -- seen}

  defp write_baseline(path, seen) do
    term = inspect(seen, limit: :infinity, printable_limit: :infinity)

    File.write!(path, [
      "# N+1 queries known to nplusone. Write it again with: NPLUSONE_BASELINE=write mix test\n",
      Code.format_string!(term),
      "\n"
    ])

    {:written, seen}
  end

  defp baseline_entry(%{call_site: {_, _, _, _} = site, query: query}) do
    {module, name, arity} = Nplusone.enclosing(site)
    {"#{inspect(module)}.#{name}/#{arity}", query}
  end

  defp baseline_entry(%{query: query}), do: {"unknown", query}

  defp report_gone(path, {:checked, _new, [_ | _] = gone}, true) do
    IO.puts(
      "\nnplusone: #{plural(length(gone), "entry", "entries")} in #{path} no longer seen. " <>
        "Drop with: NPLUSONE_BASELINE=write mix test"
    )

    Enum.each(gone, &IO.puts("  #{entry(&1)}"))
  end

  defp report_gone(_path, _checked, _full_run?), do: :ok

  defp report_baseline(path, {:written, seen}),
    do:
      IO.puts("\nnplusone: wrote #{plural(length(seen), "N+1 query", "N+1 queries")} to #{path}")

  defp report_baseline(path, :not_written),
    do: IO.puts("\nnplusone: #{path} not written, because some tests failed")

  defp report_baseline(path, :missing),
    do:
      IO.puts(
        "\nnplusone: no baseline at #{path}. Write it with: NPLUSONE_BASELINE=write mix test"
      )

  defp report_baseline(path, {:checked, new, _gone}) do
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

  # A LiveView or Task finds the test through $callers.
  defp current_test do
    [self() | Process.get(:"$callers", [])]
    |> Enum.filter(&(is_pid(&1) and node(&1) == node()))
    |> Enum.find_value(&(test_label(&1) || test_on_stack(&1)))
  end

  # ExUnit labels test processes {module, test_name} since Elixir 1.19.
  defp test_label(pid) do
    case :erlang.process_info(pid, {:dictionary, :"$process_label"}) do
      {_, {module, name}} when is_atom(module) and is_atom(name) -> {module, name}
      _ -> nil
    end
  rescue
    # {:dictionary, key} needs OTP 26.2. Older releases raise badarg.
    ArgumentError -> nil
  end

  # Before 1.19 the only trace of the test is its function, Module."test name"/1,
  # on the process's stack. :current_stacktrace is cut to the innermost frames,
  # so read the full :backtrace, which is text. The name only counts if the
  # module has that test, so a change in the format loses names but can't
  # give wrong ones.
  @frame ~r/Return addr \w+ \(('Elixir\.[^']+':'(?:[^'\\]|\\.)+')\/1 \+/

  defp test_on_stack(pid) do
    with {:backtrace, text} <- :erlang.process_info(pid, :backtrace) do
      @frame
      |> Regex.scan(text, capture: :all_but_first)
      |> Enum.find_value(fn [frame] -> test_in_frame(frame) end)
    end
  end

  defp test_in_frame(frame) do
    with {:ok, [{:atom, _, module}, {:":", _}, {:atom, _, name}], _} <-
           :erl_scan.string(String.to_charlist(frame)),
         true <- function_exported?(module, :__ex_unit__, 0),
         true <- Enum.any?(module.__ex_unit__().tests, &(&1.name == name)) do
      {module, name}
    else
      _ -> nil
    end
  end
end

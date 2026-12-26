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
  """

  @table Nplusone.Seen

  @doc "Records detections and prints the summary when the suite ends."
  @spec start() :: :ok
  def start do
    :persistent_term.put(__MODULE__, true)
    ExUnit.after_suite(fn _result -> IO.write(summary()) end)
  end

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
      "\n  #{site(first.call_site)}\n    #{query}\n",
      "    found #{plural(length(seen), "time")}, up to #{max} queries each",
      if(tests == [], do: "", else: ", in:"),
      Enum.map(Enum.take(tests, 5), fn {module, name} -> "\n      #{inspect(module)} #{name}" end),
      more,
      "\n    #{Nplusone.Detection.hint(first)}\n"
    ]
  end

  defp site(nil), do: "(call site unknown: set stacktrace: true in the repo config)"
  defp site(:unknown), do: "(call site unknown)"
  defp site(entry), do: Exception.format_stacktrace_entry(entry)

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

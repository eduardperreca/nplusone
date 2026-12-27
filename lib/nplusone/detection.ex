defmodule Nplusone.Detection do
  @moduledoc """
  One N+1 query found in a scope.

    * `:query` - the SQL, with `$1`-style placeholders
    * `:count` - how many times it ran in the scope
    * `:call_site` - the stacktrace entry in your code that ran it. `nil`
      when the repo is not configured with `stacktrace: true`. `:unknown`
      when no frame from your code was on the stack, which happens when a
      function run in a `Task` ends with the repo call (a tail call)
    * `:scope` - a label for the scope, such as `"GET /posts"`, or `nil`
    * `:repo`, `:source` - the repo and table from Ecto's telemetry metadata
  """

  defstruct [:repo, :source, :query, :count, :call_site, :scope]

  @type t :: %__MODULE__{
          repo: module(),
          source: String.t() | nil,
          query: String.t(),
          count: pos_integer(),
          call_site: Exception.stacktrace_entry() | :unknown | nil,
          scope: String.t() | nil
        }

  @doc "Formats a detection as the multi-line message used by `:log` and `:raise` modes."
  @spec format(t()) :: String.t()
  def format(%__MODULE__{} = d) do
    scope = if d.scope, do: " in #{d.scope}", else: ""

    """
    N+1 query: ran #{d.count} times with different params#{scope}

        #{site(d.call_site)}

        #{d.query}

    #{hint(d)}\
    """
  end

  @doc false
  def site(nil), do: "(call site unknown: set stacktrace: true in the repo config)"

  def site(:unknown),
    do: "(call site unknown: the repo call was a tail call in a spawned process)"

  def site(entry), do: Exception.format_stacktrace_entry(entry)

  @doc "The one-line hint at the end of `format/1`."
  @spec hint(t()) :: String.t()
  def hint(%__MODULE__{source: nil}), do: generic_hint()

  def hint(%__MODULE__{source: source, query: query}) do
    # Postgres writes "col" = $1, MySQL `col` = ?, SQLite "col" = ?.
    case Regex.run(~r/ WHERE \(\w+\.["`](\w+)["`] = (?:\$1|\?)\)/, query) do
      [_, "id"] ->
        "hint: #{source} is fetched one id at a time. Preload the association, " <>
          "or load all rows in one query with where: x.id in ^ids."

      [_, column] ->
        if String.ends_with?(column, "_id") do
          "hint: #{source} is loaded one #{column} at a time. Preload the association " <>
            "with Repo.preload/2, or preload: in the first query."
        else
          generic_hint()
        end

      nil ->
        generic_hint()
    end
  end

  defp generic_hint,
    do:
      "hint: the query runs once per item. Load all rows in one query " <>
        "(Repo.preload/2, a join, or where: x.field in ^values)."
end

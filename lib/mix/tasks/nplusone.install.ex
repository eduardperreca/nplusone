if Code.ensure_loaded?(Igniter) do
  defmodule Mix.Tasks.Nplusone.Install do
    @shortdoc "Sets up nplusone in a Phoenix or Ecto project"
    @moduledoc """
    #{@shortdoc}.

        mix igniter.install nplusone

    It changes these files, and shows the diff before writing:

      * `config/dev.exs` and `config/test.exs`: `stacktrace: true` on each
        repo, and `config :nplusone, attach: [event_prefix: ...]`
      * the Phoenix endpoint: `plug Nplusone.Plug` before the router
      * `test/test_helper.exs`: `Nplusone.ExUnit.start()`, for the end-of-suite
        summary
    """
    use Igniter.Mix.Task

    alias Igniter.Code.{Common, Function}
    alias Igniter.Libs.{Ecto, Phoenix}
    alias Igniter.Project.Application, as: ProjectApplication
    alias Igniter.Project.Config
    alias Igniter.Project.Module, as: ProjectModule

    @impl Igniter.Mix.Task
    def info(_argv, _composing_task) do
      %Igniter.Mix.Task.Info{group: :nplusone, example: "mix igniter.install nplusone"}
    end

    @impl Igniter.Mix.Task
    def igniter(igniter) do
      app = ProjectApplication.app_name(igniter)
      {igniter, repos} = Ecto.list_repos(igniter)

      if repos == [] do
        Igniter.add_warning(igniter, "nplusone: no Ecto repo found, nothing to set up.")
      else
        igniter
        |> configure(app, repos)
        |> add_plug()
        |> add_summary()
      end
    end

    defp configure(igniter, app, repos) do
      prefixes = Enum.map(repos, &telemetry_prefix/1)
      prefix = if match?([_], prefixes), do: hd(prefixes), else: prefixes

      Enum.reduce(["dev.exs", "test.exs"], igniter, fn file, igniter ->
        igniter =
          Enum.reduce(repos, igniter, fn repo, igniter ->
            Config.configure(igniter, file, app, [repo, :stacktrace], true)
          end)

        Config.configure_new(igniter, file, :nplusone, [:attach], event_prefix: prefix)
      end)
    end

    # Ecto's default: MyApp.Repo emits [:my_app, :repo, :query].
    defp telemetry_prefix(repo) do
      repo |> Module.split() |> Enum.map(&(&1 |> Macro.underscore() |> String.to_atom()))
    end

    defp add_plug(igniter) do
      {igniter, router} = Phoenix.select_router(igniter)
      {igniter, endpoint} = Phoenix.select_endpoint(igniter, router)

      if router && endpoint do
        ProjectModule.find_and_update_module!(
          igniter,
          endpoint,
          &insert_plug(&1, router, endpoint)
        )
      else
        Igniter.add_notice(
          igniter,
          "nplusone: no Phoenix endpoint found. Use Nplusone.scope/2 or add `plug Nplusone.Plug` to your plug pipeline."
        )
      end
    end

    defp insert_plug(zipper, router, endpoint) do
      with :error <- plug_call(zipper, Nplusone.Plug),
           {:ok, router_plug} <- plug_call(zipper, router) do
        {:ok, Common.add_code(router_plug, "plug Nplusone.Plug", placement: :before)}
      else
        {:ok, _already_there} ->
          {:ok, zipper}

        :error ->
          {:warning,
           "nplusone: could not find `plug #{inspect(router)}` in #{inspect(endpoint)}. " <>
             "Add `plug Nplusone.Plug` on the line before it."}
      end
    end

    defp plug_call(zipper, module) do
      Function.move_to_function_call_in_current_scope(
        zipper,
        :plug,
        [1, 2],
        &Function.argument_equals?(&1, 0, module)
      )
    end

    defp add_summary(igniter) do
      Igniter.update_elixir_file(igniter, "test/test_helper.exs", fn zipper ->
        with :error <- Function.move_to_function_call(zipper, {Nplusone.ExUnit, :start}, 0),
             {:ok, start} <- Function.move_to_function_call(zipper, {ExUnit, :start}, [0, 1]) do
          {:ok, Common.add_code(start, "Nplusone.ExUnit.start()", placement: :before)}
        else
          {:ok, _already_there} -> {:ok, zipper}
          :error -> {:ok, zipper}
        end
      end)
    end
  end
else
  defmodule Mix.Tasks.Nplusone.Install do
    @shortdoc "Sets up nplusone (needs igniter)"
    @moduledoc "Run it with `mix igniter.install nplusone`, which needs the igniter package."
    use Mix.Task

    @impl Mix.Task
    def run(_argv) do
      Mix.shell().error("mix nplusone.install needs igniter. Run: mix igniter.install nplusone")
    end
  end
end

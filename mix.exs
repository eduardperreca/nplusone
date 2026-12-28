defmodule Nplusone.MixProject do
  use Mix.Project

  @version "0.5.0"
  @source_url "https://github.com/eduardperreca/nplusone"

  def project do
    [
      app: :nplusone,
      version: @version,
      elixir: "~> 1.17",
      elixirc_paths: if(Mix.env() == :test, do: ["lib", "test/support"], else: ["lib"]),
      deps: deps(),
      dialyzer: [
        plt_add_apps: [:plug, :ex_unit, :mix, :igniter, :phoenix_live_dashboard],
        plt_local_path: "plts",
        plt_core_path: "plts"
      ],
      description:
        "Detect N+1 queries in Ecto from repo telemetry, per request, LiveView event, Oban job or test.",
      package: [
        licenses: ["MIT"],
        links: %{"GitHub" => @source_url},
        files: ~w(lib mix.exs README.md LICENSE CHANGELOG.md .formatter.exs)
      ],
      docs: [
        main: "Nplusone",
        extras: [
          "README.md",
          "guides/getting_started.md",
          "guides/fixing_n_plus_one.md",
          "guides/testing.md",
          "guides/production.md",
          "guides/how_it_works.md",
          "CHANGELOG.md"
        ],
        groups_for_extras: [Guides: ~r"guides/"],
        groups_for_modules: [
          Integrations: [Nplusone.Plug, Nplusone.DashboardPage],
          Testing: [Nplusone.ExUnit]
        ],
        source_url: @source_url,
        source_ref: "v#{@version}"
      ]
    ]
  end

  def application, do: [mod: {Nplusone.Application, []}, extra_applications: [:logger]]

  defp deps do
    [
      {:telemetry, "~> 1.0"},
      {:plug, "~> 1.14", optional: true},
      {:igniter, "~> 0.6", optional: true},
      {:phoenix_live_dashboard, "~> 0.8", optional: true},
      {:ecto_sql, "~> 3.10", only: :test},
      {:postgrex, ">= 0.0.0", only: :test},
      {:myxql, ">= 0.0.0", only: :test},
      {:ecto_sqlite3, ">= 0.0.0", only: :test},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:oban, "~> 2.19", only: :test},
      {:ex_doc, ">= 0.0.0", only: :dev, runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end
end

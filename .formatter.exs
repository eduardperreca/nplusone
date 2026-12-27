# Used by "mix format"
[
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"],
  # Macros from test-only deps (Ecto, Phoenix), which import_deps can't load in :dev.
  locals_without_parens: [
    plug: 1,
    plug: 2,
    pipe_through: 1,
    live: 2,
    live_dashboard: 2,
    socket: 3,
    schema: 2,
    field: 2,
    has_many: 2,
    belongs_to: 2
  ]
]

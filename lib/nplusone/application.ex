defmodule Nplusone.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    Supervisor.start_link([Nplusone.Store], strategy: :one_for_one, name: Nplusone.Supervisor)
  end
end

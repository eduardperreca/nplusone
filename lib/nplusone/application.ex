defmodule Nplusone.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    with {:ok, pid} <-
           Supervisor.start_link([Nplusone.Store],
             strategy: :one_for_one,
             name: Nplusone.Supervisor
           ) do
      attach_from_config()
      {:ok, pid}
    end
  end

  # config :nplusone, attach: [event_prefix: [:my_app, :repo]]
  def attach_from_config do
    case Application.get_env(:nplusone, :attach) do
      nil -> :ok
      opts -> Nplusone.attach(opts)
    end
  end
end

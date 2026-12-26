if Code.ensure_loaded?(Plug.Conn) do
  defmodule Nplusone.Plug do
    @moduledoc """
    Checks each request as one scope. Add it to your endpoint, before the router:

        plug Nplusone.Plug

    Takes the same options as `Nplusone.scope/2`. The report runs just before
    the response is sent, so in `:raise` mode the request fails.
    """

    @behaviour Plug

    @impl true
    def init(opts), do: Nplusone.validate_scope_opts!(opts)

    @impl true
    def call(conn, opts) do
      Nplusone.start(:plug, "#{conn.method} #{conn.request_path}", opts)

      Plug.Conn.register_before_send(conn, fn conn ->
        Nplusone.finish()
        conn
      end)
    end
  end
end

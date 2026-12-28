# Fixing an N+1

An N+1 is one query for a list, and then one more for each item in it. The fix is
always the same idea: ask for everything at once. These are the usual cases.

## An association for each item

```elixir
# before: one query per post
posts = Repo.all(Post)
Enum.map(posts, fn post -> {post, Repo.all(Ecto.assoc(post, :comments))} end)
```

```elixir
# after: two queries
Post |> Repo.all() |> Repo.preload(:comments)
```

Nested associations work too: `Repo.preload(posts, comments: :author)`.

To filter or sort what is loaded, preload with a query:

```elixir
recent = from c in Comment, where: c.inserted_at > ^since, order_by: [desc: c.inserted_at]
Repo.preload(posts, comments: recent)
```

## A record for each id

```elixir
# before
Enum.map(ids, &Repo.get(Product, &1))
```

```elixir
# after
products = Repo.all(from p in Product, where: p.id in ^ids)
by_id = Map.new(products, &{&1.id, &1})
Enum.map(ids, &by_id[&1])
```

The map restores the order of `ids`, which the database doesn't keep.

## A count for each item

```elixir
# before
Enum.map(posts, fn post ->
  Repo.aggregate(from(c in Comment, where: c.post_id == ^post.id), :count)
end)
```

```elixir
# after
ids = Enum.map(posts, & &1.id)

counts =
  from(c in Comment,
    where: c.post_id in ^ids,
    group_by: c.post_id,
    select: {c.post_id, count(c.id)}
  )
  |> Repo.all()
  |> Map.new()

Enum.map(posts, &Map.get(counts, &1.id, 0))
```

Posts without comments aren't in the result, hence the default `0`.

## The latest of each

Preloading every comment to show only the last one loads far too much. In Postgres,
`distinct` keeps the first row for each post:

```elixir
latest =
  from c in Comment,
    where: c.post_id in ^ids,
    distinct: c.post_id,
    order_by: [asc: c.post_id, desc: c.inserted_at]
```

## A LiveComponent that loads its own data

Each component in a list runs its `update/2`, and so its query. Load the data in
the parent and pass it down, or implement `update_many/1`, which receives all the
components at once:

```elixir
def update_many(assigns_sockets) do
  ids = Enum.map(assigns_sockets, fn {assigns, _socket} -> assigns.id end)
  users = Map.new(Repo.all(from u in User, where: u.id in ^ids), &{&1.id, &1})

  Enum.map(assigns_sockets, fn {assigns, socket} ->
    Phoenix.Component.assign(socket, :user, users[assigns.id])
  end)
end
```

## When it isn't a problem

Some repeated queries are fine: a list that never has more than a few items, or a
cache that fills itself once. Tell `nplusone` to leave them alone:

```elixir
config :nplusone,
  attach: [
    event_prefix: [:my_app, :repo],
    allow: [{:source, "settings"}, {MyApp.Cache, :warm}]
  ]
```

`{:source, "settings"}` matches every query on that table. Strings and regexes match
the SQL. Modules, `{module, function}` and
`{module, function, arity}` match the line that ran the query.

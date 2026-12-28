[English](api.md) | [Português (Brasil)](api.pt-BR.md)

# API reference

## `use Skeleton.Service, opts`

| Option | Default | Description |
| --- | --- | --- |
| `:repo` | `config :skeleton_service, :repo` | Repository used by `commit_transaction` |

With no repository in either place, compilation fails with
`RuntimeError: Repo required`. The value is fixed at compile time: after changing
the configuration, run `mix compile --force`.

```elixir
use Skeleton.Service
use Skeleton.Service, repo: App.ReportingRepo
```

The macro defines in the module (all public): `begin_transaction/1`, `run/3`,
`run/2`, `enqueue/2`, `commit_transaction/1`, `commit_transaction/2` and
`return/2`, plus the `@module` and `@repo` attributes.

The library defines no behaviour and no callbacks.

## Pipeline functions

### `begin_transaction(service)`

Takes the service struct and returns an `Ecto.Multi`. Each field becomes a step
that returns its own value. It also creates the process task queue, if there is
none. Nothing touches the database yet. It only accepts structs.

### The `service` map

It is what the functions receive (not the struct, so `%__MODULE__{}` does not
match):

- the struct fields;
- the result of each previous step, by name;
- `:queue_pid` and `:queue_started_here?` (internal, do not change them).

### `run(multi, name, fun)`

A step **inside** the transaction. `fun.(service)` must return `{:ok, value}` or
`{:error, reason}`; any other return raises `RuntimeError`. `{:error, _}` rolls
the transaction back and skips the rest.

### `commit_transaction(multi, opts \\ [])`

Runs `repo.transaction(multi, opts)`. `opts` goes straight to Ecto
(`timeout: 30_000`, for example). Returns `{:ok, service}` or
`{:error, step, value, changes}`.

### `run(result, fun)`

Runs `fun.(service)` right away if the result is `{:ok, service}`. The return
value is **ignored**, including `{:error, _}`. On error, `fun` is not called.
Exceptions reach the caller, with the transaction already committed.

### `enqueue(result, fun)`

Stores `{fun, service}` if the result is a success. The functions run in the
`return/2` of the outermost service, in the same process, in the order they were
enqueued. Return values are ignored. It is neither asynchronous nor persistent.
It can only be used after `commit_transaction`.

### `return(result, name)`

| Input | Output | Queue (if this service created it) |
| --- | --- | --- |
| success | `{:ok, service[name]}` (`nil` if the key does not exist) | run and stopped |
| error | `{:error, step_value}` | discarded and stopped |

## `Skeleton.Service` (module functions)

`begin_transaction/2`, `run/3`, `run/2`, `enqueue/2`, `commit_transaction/3` and
`return/2` are public and used by the injected functions. In services, prefer the
injected ones. `commit_transaction/3` takes `(multi, repo, opts)`.

Types: `Skeleton.Service.service/0` (map) and
`Skeleton.Service.transaction_result/0` (available from the documentation added
after the 3.1.0 release on Hex).

## `Skeleton.Service.Config`

- `repo/0`: configured repository or `nil`.
- `config(key, default \\ nil)`: `Application.get_env(:skeleton_service, key, default)`.

## `Skeleton.Service.TaskQueue`

Internal use: one `Agent` per process, registered in `:global`.

| Function | Effect |
| --- | --- |
| `start_link/0` | Creates the process queue (`{:error, {:already_started, pid}}` if it exists) |
| `enqueue(fun, map)` | Appends to the end |
| `tasks/0` | Lists `[{fun, map}]` |
| `perform/0` | Runs in order and stops |
| `stop/0` | Stops, discarding the tasks |

All of them except `start_link/0` require the queue to exist.

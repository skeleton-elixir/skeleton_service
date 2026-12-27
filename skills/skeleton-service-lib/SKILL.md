---
name: skeleton-service-lib
description: How to install, configure and use the skeleton_service Elixir library (Skeleton.Service) - services as a pipeline on top of Ecto.Multi with begin_transaction, run, enqueue, commit_transaction and return. Use when adding the skeleton_service dependency, writing or reviewing a module with `use Skeleton.Service` (or `use App.Service`), writing service tests, or diagnosing errors such as "Repo required", "rollback is rolling back unexpectedly", "is already a member of the Ecto.Multi" or enqueued tasks that do not run.
---

[English](SKILL.md) | [Português (Brasil)](SKILL.pt-BR.md)

# Skeleton Service

A **service** is a module that represents an action of the application (create an
account, update a profile). It takes a struct and chains steps on top of
`Ecto.Multi`:

```
begin_transaction → run/3 ... → commit_transaction → run/2 · enqueue/2 → return
                    └─ inside the transaction ─┘     └ only on success ┘
```

This guide describes version 3.1.0 (branch `master`). Before applying it, check
the installed version in `deps/skeleton_service/mix.exs`; another major version
may have a different API.

## References

- [references/api.md](references/api.md): every function, macro, option and type.
- [references/examples.md](references/examples.md): complete services, nesting and tests.
- [references/troubleshooting.md](references/troubleshooting.md): common errors and limitations.

## Installation

1. Add the dependency:

   ```elixir
   # mix.exs
   defp deps do
     [
       {:skeleton_service, github: "skeleton-elixir/skeleton_service"},
       # or the version published on Hex: {:skeleton_service, "~> 3.1"}
       {:ecto_sql, "~> 3.0"},
       {:postgrex, ">= 0.0.0"}
     ]
   end
   ```

   The library depends on `ecto_sql`; the database driver belongs to the
   application.

2. `mix deps.get`

3. Configure the default repository in `config/config.exs` (not in `runtime.exs`,
   since the value is read at compile time):

   ```elixir
   config :skeleton_service, repo: App.Repo
   ```

4. (Recommended) Create the base module:

   ```elixir
   # lib/app/service.ex
   defmodule App.Service do
     import Skeleton.Service, only: [run: 3]

     defmacro __using__(opts) do
       quote do
         use Skeleton.Service, unquote(opts)

         import App.Service
         import Ecto.{Changeset, Query}

         alias App.Repo
       end
     end

     # Step that any service can reuse
     def add_info(multi) do
       run(multi, :info, fn _service -> {:ok, "INFO"} end)
     end
   end
   ```

There is no process to add to the supervision tree and there are no migrations.

## Quick start

```elixir
defmodule App.Accounts.UserCreate do
  use App.Service

  alias App.Accounts.User

  defstruct params: %{}

  def perform(%__MODULE__{} = service) do
    service
    |> begin_transaction()
    |> run(:changeset, &changeset/1)
    |> run(:user, &create_user/1)
    |> commit_transaction()
    |> enqueue(&notify/1)
    |> return(:user)
  end

  defp changeset(service) do
    {:ok, %User{} |> cast(service.params, [:name, :email]) |> validate_required([:email])}
  end

  defp create_user(service), do: Repo.insert(service.changeset)

  defp notify(service), do: App.Mailer.welcome(service.user)
end

UserCreate.perform(%UserCreate{params: %{email: "a@example.com"}})
#=> {:ok, %App.Accounts.User{}} or {:error, %Ecto.Changeset{}}
```

(`App.Mailer` stands for a module of your application.)

## Conventions

- One module per action, named `<Resource><Action>` (`UserCreate`, `UserUpdate`).
- Input goes in `defstruct`; use `@enforce_keys` for what is mandatory.
- Entry function `perform/1` (a convention, the library does not require it).
- Steps in private functions that return `{:ok, v}` or `{:error, reason}`.
- The context (`App.Accounts`) builds the struct and calls `perform/1`.
- Email, webhooks and other external effects go in `enqueue/2`, never in `run/3`.
- The last step is always `return/2`; without it the process queue is not stopped.

## Rules that prevent bugs

1. Always end the pipeline with `return/2`.
2. A step name cannot repeat a struct field or a previous step.
3. When you call a service inside `run/3`, propagate its `{:error, _}`.
4. Do not raise on purpose in the pipeline: return `{:error, _}`.
5. Do not call services from inside an enqueued task if they use `enqueue/2`.
6. Do not wrap a service in `Repo.transaction/1` if it uses `enqueue/2`.

## Installing this skill in the application

From the root of the application:

```sh
mkdir -p .claude/skills
# symbolic link: follows the dependency's updates
ln -s ../../deps/skeleton_service/skills/skeleton-service-lib .claude/skills/skeleton-service-lib
# or a copy: can be committed, but has to be redone on every update
cp -R deps/skeleton_service/skills/skeleton-service-lib .claude/skills/
```

The link only resolves after `mix deps.get`. The skill comes with the `github:`
dependency; the 3.1.0 release on Hex does **not** include it.

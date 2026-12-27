defmodule Skeleton.Service do
  @moduledoc """
  Base for writing services: actions of the application (creating an account,
  updating a profile, etc.) executed as a pipeline on top of `Ecto.Multi`.

  A service is a module with a struct (the input) and a function that chains
  steps. The name `perform/1` is a convention, not a requirement of the library.

      defmodule App.Accounts.UserCreate do
        use Skeleton.Service, repo: App.Repo

        import Ecto.Changeset

        defstruct params: %{}

        def perform(%__MODULE__{} = service) do
          service
          |> begin_transaction()
          |> run(:changeset, &changeset/1)
          |> run(:user, &create_user/1)
          |> commit_transaction()
          |> run(&log_creation/1)
          |> enqueue(&send_welcome/1)
          |> return(:user)
        end

        defp changeset(service) do
          changeset =
            %App.Accounts.User{}
            |> cast(service.params, [:name, :email])
            |> validate_required([:name, :email])

          {:ok, changeset}
        end

        defp create_user(service), do: App.Repo.insert(service.changeset)

        defp log_creation(service), do: IO.puts("Created: " <> service.user.email)

        defp send_welcome(service), do: IO.puts("Welcome, " <> service.user.name)
      end

  ## The `service` map

  Step functions do not receive the struct but a **map** with:

    * each struct field (for example, `service.params`);
    * the result of each previous step, under the step name (`service.user`);
    * `:queue_pid` and `:queue_started_here?`, used internally by the queue.

  Names must be unique: a step with the same name as a struct field, another step
  or one of the internal keys makes `Ecto.Multi` raise an error.

  ## Inside and outside the transaction

    * `run/3` adds a step that runs **inside** the transaction.
    * `commit_transaction/3` executes the transaction.
    * `run/2` runs **immediately** after the transaction, only on success.
    * `enqueue/2` defers the function to the `return/2` of the outermost service
      of the process, only on success.

  ## Nested services

  A service can call another one. There is a single task queue per process, and
  whoever created it (the outermost service) is the one that runs or discards it.

    * The `run/2` of the inner service runs right away, that is, **before** the
      outer service commits if the call is inside one of its steps. For side
      effects that depend on the commit, use `enqueue/2`.
    * If the outer step calls an inner service, **propagate its error**
      (`{:error, reason}`). If the inner one fails and the outer step returns
      `{:ok, _}`, Ecto raises `RuntimeError` (unexpected rollback).

  ## Known limitations

    * If an exception interrupts the pipeline (in a step, in `run/2` or in an
      enqueued task), the process queue is not stopped. While the process lives,
      the next services in it accumulate tasks that are **never executed**.
    * A service called **from inside an enqueued task** does not get its own
      tasks executed.
  """

  alias Skeleton.Service.TaskQueue
  alias Ecto.Multi

  @typedoc "Map accumulated across the steps: struct fields plus results."
  @type service :: map()

  @typedoc "Result of `commit_transaction/3`."
  @type transaction_result :: {:ok, service()} | {:error, term(), term(), service()}

  @doc """
  Injects the pipeline functions into the module, already bound to the repository.

  Functions defined in the module that calls `use`: `begin_transaction/1`,
  `run/3`, `run/2`, `enqueue/2`, `commit_transaction/1,2` and `return/2`.

  ## Options

    * `:repo` - Ecto repository used by `commit_transaction/2`. If omitted, uses
      `config :skeleton_service, repo: App.Repo`. With neither of them,
      compilation fails with `"Repo required"`.

  The repository is read at **compile time**: when you change the configuration,
  recompile the services.

      use Skeleton.Service
      use Skeleton.Service, repo: App.OtherRepo
  """
  defmacro __using__(opts \\ []) do
    alias Skeleton.Service
    alias Skeleton.Service.Config

    quote do
      @module __MODULE__
      @repo unquote(opts[:repo]) || Config.repo() || raise("Repo required")

      def begin_transaction(service), do: Service.begin_transaction(service, @module)
      def run(multi, name, fun), do: Service.run(multi, name, fun)
      def run(result, fun), do: Service.run(result, fun)
      def enqueue(result, fun), do: Service.enqueue(result, fun)

      def commit_transaction(multi, opts \\ []),
        do: Service.commit_transaction(multi, @repo, opts)

      def return(result, resource_name), do: Service.return(result, resource_name)
    end
  end

  @doc """
  Starts the pipeline: turns the service struct into an `Ecto.Multi`.

  Each struct field becomes a `Multi` step that just returns its value, and the
  process task queue is created if it does not exist yet. Nothing runs on the
  database until `commit_transaction/3`.

  In the service module, call `begin_transaction(service)`.
  """
  @spec begin_transaction(struct(), module()) :: Multi.t()
  def begin_transaction(service, _module) do
    {queue_pid, started_here?} = task_queue_start()

    service
    |> Map.from_struct()
    |> Map.put(:queue_pid, queue_pid)
    |> Map.put(:queue_started_here?, started_here?)
    |> Enum.reduce(Multi.new(), fn {key, value}, acc ->
      run(acc, key, fn _changes -> {:ok, value} end)
    end)
  end

  @doc """
  Adds to the `Multi` a step that runs inside the transaction.

  `fun` receives the `t:service/0` map and must return `{:ok, value}` or
  `{:error, reason}`. The value is available as `service[name]` in the following
  steps; an error rolls the transaction back and stops the remaining steps.

      multi
      |> run(:user, fn service -> App.Repo.insert(service.changeset) end)
  """
  @spec run(Multi.t(), term(), (service() -> {:ok, term()} | {:error, term()})) :: Multi.t()
  def run(multi, name, fun) do
    Multi.run(multi, name, fn _repo, service ->
      fun.(service)
    end)
  end

  @doc """
  Runs `fun` right after the transaction, if it succeeded.

  The return value of `fun` is **ignored**: the result goes on unchanged in the
  pipeline, even if `fun` returns `{:error, _}`. If the transaction failed, `fun`
  is not called. Exceptions are not caught (and the transaction has already been
  committed).

      result
      |> run(fn service -> IO.inspect(service.user) end)
  """
  @spec run(transaction_result(), (service() -> term())) :: transaction_result()
  def run({:error, _, _, _} = error, _fun), do: error

  def run({:ok, service}, fun) do
    fun.(service)
    {:ok, service}
  end

  @doc """
  Defers the execution of `fun` to the `return/2` of the outermost service.

  Use it after `commit_transaction/3` for effects that must only happen if
  everything went well (sending an email, publishing an event, etc.). The tasks
  run in the same process, in the order they were enqueued, and receive the
  `service` map of the service that enqueued them. Their return value is ignored.
  If the outer service fails, they are discarded. This is not a persistent or
  asynchronous queue.

      result
      |> enqueue(fn service -> App.Mailer.welcome(service.user) end)

  See the limitations in `Skeleton.Service`.
  """
  @spec enqueue(transaction_result(), (service() -> term())) :: transaction_result()
  def enqueue({:ok, service}, fun) do
    TaskQueue.enqueue(fun, service)
    {:ok, service}
  end

  def enqueue({:error, _, _, _} = error, _fun), do: error

  @doc """
  Executes the `Multi` with `repo.transaction(multi, opts)`.

  `opts` are the repository options, such as `:timeout`. In the service module,
  call `commit_transaction(multi)` or `commit_transaction(multi, timeout: 30_000)`.
  """
  @spec commit_transaction(Multi.t(), module(), keyword()) :: transaction_result()
  def commit_transaction(multi, repo, opts) do
    repo.transaction(multi, opts)
  end

  @doc """
  Ends the pipeline and converts the transaction result.

    * Success: returns `{:ok, service[resource_name]}` (`{:ok, nil}` if the key
      does not exist). In the outermost service, it first runs the enqueued
      tasks.
    * Error: returns `{:error, value}`, with the value returned by the step that
      failed (usually an `Ecto.Changeset`). In the outermost service, it discards
      the enqueued tasks.

      return(result, :user)
      #=> {:ok, %App.Accounts.User{}} or {:error, %Ecto.Changeset{}}
  """
  @spec return(transaction_result(), term()) :: {:ok, term()} | {:error, term()}
  def return({:error, _, changeset, service}, _resource_name) do
    if service.queue_started_here?, do: TaskQueue.stop()
    {:error, changeset}
  end

  def return({:ok, service}, resource_name) do
    if service.queue_started_here?, do: TaskQueue.perform()
    {:ok, Map.get(service, resource_name)}
  end

  # If the process queue already exists, this is a nested service: it enqueues
  # into it, but the service that created it is the one that runs or discards it.
  defp task_queue_start() do
    case TaskQueue.start_link() do
      {:ok, pid} -> {pid, true}
      {:error, {_, pid}} -> {pid, false}
    end
  end
end

defmodule Skeleton.Service.TaskQueue do
  @moduledoc """
  In-memory queue of the deferred tasks of a service.

  It is one `Agent` per calling process, registered in `:global` and linked to
  it. The functions of this module always act on the queue of the current
  process. It is used internally by `Skeleton.Service`; in a service, prefer
  `Skeleton.Service.enqueue/2`.

      {:ok, _pid} = Skeleton.Service.TaskQueue.start_link()
      :ok = Skeleton.Service.TaskQueue.enqueue(&IO.inspect/1, %{id: 1})
      :ok = Skeleton.Service.TaskQueue.perform()
      # prints %{id: 1} and stops the queue
  """

  use Agent

  @doc """
  Creates the queue of the current process.

  Returns `{:error, {:already_started, pid}}` if it already exists.
  """
  @spec start_link() :: {:ok, pid()} | {:error, any()}
  def start_link() do
    Agent.start_link(fn -> [] end, name: name())
  end

  @doc "Stops the queue, discarding the tasks. The queue must exist."
  @spec stop() :: :ok
  def stop do
    Agent.stop(name())
  end

  @doc "Appends `{fun, service}` to the end of the queue, which must exist."
  @spec enqueue((map() -> term()), map()) :: :ok
  def enqueue(fun, service) do
    Agent.update(name(), &(&1 ++ [{fun, service}]))
  end

  @doc "Lists the pending tasks, in execution order."
  @spec tasks() :: [{(map() -> term()), map()}]
  def tasks() do
    Agent.get(name(), & &1)
  end

  @doc """
  Runs `fun.(service)` for each task, in order, and stops the queue.

  Tasks enqueued during the execution are not run. If a task raises an exception,
  the following ones do not run and the queue stays alive.
  """
  @spec perform() :: :ok
  def perform() do
    Enum.each(tasks(), fn {fun, service} ->
      fun.(service)
    end)

    stop()
  end

  # One name per calling process, which lets nested services find the queue
  # created by the outer service.
  defp name() do
    {:global, "task_queue_for_#{inspect(self())}"}
  end
end

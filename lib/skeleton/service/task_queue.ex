defmodule Skeleton.Service.TaskQueue do
  @moduledoc """
  Fila em memória das tarefas adiadas de um serviço.

  É um `Agent` por processo chamador, registrado em `:global` e ligado
  (`link`) a ele. As funções deste módulo sempre agem sobre a fila do processo
  atual. É usado internamente por `Skeleton.Service`; em um serviço, prefira
  `Skeleton.Service.enqueue/2`.

      {:ok, _pid} = Skeleton.Service.TaskQueue.start_link()
      :ok = Skeleton.Service.TaskQueue.enqueue(&IO.inspect/1, %{id: 1})
      :ok = Skeleton.Service.TaskQueue.perform()
      # imprime %{id: 1} e encerra a fila
  """

  use Agent

  @doc """
  Cria a fila do processo atual.

  Devolve `{:error, {:already_started, pid}}` se ela já existir.
  """
  @spec start_link() :: {:ok, pid()} | {:error, any()}
  def start_link() do
    Agent.start_link(fn -> [] end, name: name())
  end

  @doc "Encerra a fila, descartando as tarefas. Ela precisa existir."
  @spec stop() :: :ok
  def stop do
    Agent.stop(name())
  end

  @doc "Acrescenta `{fun, service}` ao fim da fila, que precisa existir."
  @spec enqueue((map() -> term()), map()) :: :ok
  def enqueue(fun, service) do
    Agent.update(name(), &(&1 ++ [{fun, service}]))
  end

  @doc "Lista as tarefas pendentes, na ordem de execução."
  @spec tasks() :: [{(map() -> term()), map()}]
  def tasks() do
    Agent.get(name(), & &1)
  end

  @doc """
  Executa `fun.(service)` para cada tarefa, em ordem, e encerra a fila.

  Tarefas enfileiradas durante a execução não são executadas. Se uma tarefa
  levantar exceção, as seguintes não rodam e a fila continua ativa.
  """
  @spec perform() :: :ok
  def perform() do
    Enum.each(tasks(), fn {fun, service} ->
      fun.(service)
    end)

    stop()
  end

  # Um nome por processo chamador, o que permite a serviços aninhados
  # encontrarem a fila criada pelo serviço externo.
  defp name() do
    {:global, "task_queue_for_#{inspect(self())}"}
  end
end

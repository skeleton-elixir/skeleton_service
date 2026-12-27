defmodule Skeleton.Service do
  @moduledoc """
  Base para escrever serviços: ações da aplicação (criar uma conta, atualizar um
  perfil etc.) executadas como um pipeline sobre `Ecto.Multi`.

  Um serviço é um módulo com uma struct (a entrada) e uma função que encadeia
  etapas. O nome `perform/1` é uma convenção, não uma exigência da biblioteca.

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

        defp log_creation(service), do: IO.puts("Criado: " <> service.user.email)

        defp send_welcome(service), do: IO.puts("Bem-vindo, " <> service.user.name)
      end

  ## O mapa `service`

  As funções das etapas não recebem a struct, e sim um **mapa** com:

    * cada campo da struct (por exemplo, `service.params`);
    * o resultado de cada etapa anterior, sob o nome da etapa (`service.user`);
    * `:queue_pid` e `:queue_started_here?`, usados internamente pela fila.

  Os nomes precisam ser únicos: uma etapa com o mesmo nome de um campo da struct,
  de outra etapa ou de uma das chaves internas faz o `Ecto.Multi` levantar erro.

  ## Dentro e fora da transação

    * `run/3` adiciona uma etapa que roda **dentro** da transação.
    * `commit_transaction/3` executa a transação.
    * `run/2` roda **imediatamente** depois da transação, apenas em caso de sucesso.
    * `enqueue/2` adia a função para o `return/2` do serviço mais externo do
      processo, apenas em caso de sucesso.

  ## Serviços aninhados

  Um serviço pode chamar outro. A fila de tarefas é uma só por processo e quem a
  criou (o serviço mais externo) é quem a executa ou descarta.

    * O `run/2` do serviço interno roda na hora, ou seja, **antes** do commit do
      serviço externo se a chamada estiver dentro de uma etapa dele. Para efeitos
      colaterais que dependem do commit, use `enqueue/2`.
    * Se a etapa externa chamar um serviço interno, **propague o erro** dele
      (`{:error, motivo}`). Se o interno falhar e a etapa externa devolver
      `{:ok, _}`, o Ecto levanta `RuntimeError` (rollback inesperado).

  ## Limitações conhecidas

    * Se uma exceção interromper o pipeline (em uma etapa, em `run/2` ou em uma
      tarefa enfileirada), a fila do processo não é encerrada. Enquanto o processo
      viver, os próximos serviços nele acumulam tarefas que **nunca são
      executadas**.
    * Um serviço chamado **de dentro de uma tarefa enfileirada** não tem as suas
      próprias tarefas executadas.
  """

  alias Skeleton.Service.TaskQueue
  alias Ecto.Multi

  @typedoc "Mapa acumulado entre as etapas: campos da struct mais resultados."
  @type service :: map()

  @typedoc "Resultado de `commit_transaction/3`."
  @type transaction_result :: {:ok, service()} | {:error, term(), term(), service()}

  @doc """
  Injeta no módulo as funções do pipeline, já ligadas ao repositório.

  Funções definidas no módulo que faz `use`: `begin_transaction/1`, `run/3`,
  `run/2`, `enqueue/2`, `commit_transaction/1,2` e `return/2`.

  ## Opções

    * `:repo` - repositório Ecto usado em `commit_transaction/2`. Se omitido, usa
      `config :skeleton_service, repo: App.Repo`. Sem nenhum dos dois, a
      compilação falha com `"Repo required"`.

  O repositório é lido na **compilação**: ao mudar a configuração, recompile os
  serviços.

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
  Inicia o pipeline: transforma a struct do serviço em um `Ecto.Multi`.

  Cada campo da struct vira uma etapa do `Multi` que apenas devolve o seu valor,
  e a fila de tarefas do processo é criada se ainda não existir. Nada é executado
  no banco até `commit_transaction/3`.

  No módulo do serviço, chame `begin_transaction(service)`.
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
  Adiciona ao `Multi` uma etapa que roda dentro da transação.

  `fun` recebe o mapa `t:service/0` e deve devolver `{:ok, valor}` ou
  `{:error, motivo}`. O valor fica disponível em `service[name]` nas etapas
  seguintes; um erro desfaz a transação e interrompe as demais etapas.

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
  Executa `fun` logo após a transação, se ela teve sucesso.

  O retorno de `fun` é **ignorado**: o resultado segue inalterado no pipeline,
  mesmo que `fun` devolva `{:error, _}`. Em caso de erro na transação, `fun` não
  é chamada. Exceções não são capturadas (e a transação já foi confirmada).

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
  Adia a execução de `fun` para o `return/2` do serviço mais externo.

  Use depois de `commit_transaction/3` para efeitos que só devem acontecer se
  tudo deu certo (enviar e-mail, publicar evento etc.). As tarefas rodam no mesmo
  processo, em ordem de enfileiramento, e recebem o mapa `service` do serviço que
  as enfileirou. O retorno delas é ignorado. Se o serviço externo falhar, são
  descartadas. Não é uma fila persistente nem assíncrona.

      result
      |> enqueue(fn service -> App.Mailer.welcome(service.user) end)

  Veja as limitações em `Skeleton.Service`.
  """
  @spec enqueue(transaction_result(), (service() -> term())) :: transaction_result()
  def enqueue({:ok, service}, fun) do
    TaskQueue.enqueue(fun, service)
    {:ok, service}
  end

  def enqueue({:error, _, _, _} = error, _fun), do: error

  @doc """
  Executa o `Multi` com `repo.transaction(multi, opts)`.

  `opts` são as opções do repositório, como `:timeout`. No módulo do serviço,
  chame `commit_transaction(multi)` ou `commit_transaction(multi, timeout: 30_000)`.
  """
  @spec commit_transaction(Multi.t(), module(), keyword()) :: transaction_result()
  def commit_transaction(multi, repo, opts) do
    repo.transaction(multi, opts)
  end

  @doc """
  Encerra o pipeline e converte o resultado da transação.

    * Sucesso: devolve `{:ok, service[resource_name]}` (`{:ok, nil}` se a chave
      não existir). No serviço mais externo, antes disso executa as tarefas
      enfileiradas.
    * Erro: devolve `{:error, valor}`, com o valor devolvido pela etapa que
      falhou (normalmente um `Ecto.Changeset`). No serviço mais externo, descarta
      as tarefas enfileiradas.

      return(result, :user)
      #=> {:ok, %App.Accounts.User{}} ou {:error, %Ecto.Changeset{}}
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

  # Se a fila do processo já existe, este é um serviço aninhado: ele enfileira
  # nela, mas quem executa ou descarta é o serviço que a criou.
  defp task_queue_start() do
    case TaskQueue.start_link() do
      {:ok, pid} -> {pid, true}
      {:error, {_, pid}} -> {pid, false}
    end
  end
end

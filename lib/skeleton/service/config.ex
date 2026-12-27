defmodule Skeleton.Service.Config do
  @moduledoc """
  Leitura da configuração da aplicação `:skeleton_service`.

      # config/config.exs
      config :skeleton_service, repo: App.Repo
  """

  @doc """
  Repositório padrão configurado, ou `nil`.

  `use Skeleton.Service` o consulta quando a opção `:repo` não é informada.

      Skeleton.Service.Config.repo()
      #=> App.Repo
  """
  @spec repo() :: term()
  def repo, do: config(:repo)

  @doc """
  Valor de `key` na configuração de `:skeleton_service`, ou `default`.

      Skeleton.Service.Config.config(:chave_inexistente, :padrao)
      #=> :padrao
  """
  @spec config(atom(), term()) :: term()
  def config(key, default \\ nil) do
    Application.get_env(:skeleton_service, key, default)
  end
end

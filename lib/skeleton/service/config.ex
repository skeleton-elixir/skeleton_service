defmodule Skeleton.Service.Config do
  @moduledoc """
  Reads the configuration of the `:skeleton_service` application.

      # config/config.exs
      config :skeleton_service, repo: App.Repo
  """

  @doc """
  Configured default repository, or `nil`.

  `use Skeleton.Service` looks it up when the `:repo` option is not given.

      Skeleton.Service.Config.repo()
      #=> App.Repo
  """
  @spec repo() :: term()
  def repo, do: config(:repo)

  @doc """
  Value of `key` in the `:skeleton_service` configuration, or `default`.

      Skeleton.Service.Config.config(:missing_key, :fallback)
      #=> :fallback
  """
  @spec config(atom(), term()) :: term()
  def config(key, default \\ nil) do
    Application.get_env(:skeleton_service, key, default)
  end
end

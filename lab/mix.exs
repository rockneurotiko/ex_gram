defmodule Lab.MixProject do
  use Mix.Project

  def project do
    [
      app: :lab,
      version: "0.1.0",
      elixir: "~> 1.15",
      deps: deps(),
      lockfile: ".state/#{System.get_env("LAB_TARGET", "default")}/mix.lock"
    ]
  end

  def application, do: [extra_applications: [:logger]]

  defp deps do
    [
      {:ex_gram, path: System.get_env("LAB_EXGRAM_PATH", ".."), override: true},
      {:req, "~> 0.5"},
      {:jason, "~> 1.4"}
    ]
  end
end

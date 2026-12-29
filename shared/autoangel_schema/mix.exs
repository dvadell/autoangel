defmodule AutoangelSchema.MixProject do
  use Mix.Project

  def project do
    [
      app: :autoangel_schema,
      version: "0.1.0",
      elixir: "~> 1.15",
      deps: deps(),
      dialyzer: [plt_add_apps: [:mix], flags: [:error_handling, :underspecs]]
    ]
  end

  def application, do: [extra_applications: [:logger]]

  defp deps do
    [
      {:ecto, "~> 3.12"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:excellent_migrations, "~> 0.1", only: [:dev, :test], runtime: false},
      {:ex_slop, "~> 0.1", only: [:dev, :test], runtime: false},
      {:credo_contrib, "~> 0.2.0", only: [:dev, :test], runtime: false},
      {:extra_credo, github: "dvadell/extra_credo", only: [:dev, :test], runtime: false},
      {:jump_credo_checks, "~> 0.4", only: [:dev], runtime: false},
      {:oeditus_credo, "~> 0.8", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:stream_data, "~> 1.1", only: [:dev, :test]}
    ]
  end
end

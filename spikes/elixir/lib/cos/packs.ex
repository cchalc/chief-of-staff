defmodule Cos.Packs do
  @moduledoc """
  Load domain packs from COS_DOMAIN_PATHS (docs/cli-contract.md#domain-packs). Any bad pack, a
  missing path, or two packs with one name is `invalid` (exit 7) for the whole command.
  """

  alias Cos.Core.Pack
  alias Cos.{Env, Error}

  @spec load() :: {:ok, [Pack.t()]} | {:error, Error.t()}
  def load do
    Enum.reduce_while(Env.domain_paths(), {:ok, []}, fn root, {:ok, acc} ->
      case load_root(root) do
        {:ok, packs} -> {:cont, {:ok, acc ++ packs}}
        {:error, _} = err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, packs} -> unique(packs)
      err -> err
    end
  end

  @doc "Load and return the pack with this name, or not_found."
  def fetch(name) do
    with {:ok, packs} <- load() do
      case Enum.find(packs, &(&1.name == name)) do
        nil -> {:error, Error.new(:not_found, "no domain named #{inspect(name)}")}
        pack -> {:ok, pack}
      end
    end
  end

  defp load_root(root) do
    if File.dir?(root) do
      root
      |> File.ls!()
      |> Enum.sort()
      |> Enum.map(&Path.join(root, &1))
      |> Enum.filter(&File.regular?(Path.join(&1, "domain.yaml")))
      |> Enum.reduce_while({:ok, []}, fn dir, {:ok, acc} ->
        case load_pack(dir) do
          {:ok, pack} -> {:cont, {:ok, [pack | acc]}}
          {:error, _} = err -> {:halt, err}
        end
      end)
      |> case do
        {:ok, packs} -> {:ok, Enum.reverse(packs)}
        err -> err
      end
    else
      {:error, Error.new(:invalid, "domain path #{root} is not a directory")}
    end
  end

  defp load_pack(dir) do
    file = Path.join(dir, "domain.yaml")

    with {:ok, raw} <- read_yaml(file),
         {:ok, pack} <- Pack.parse(raw, Path.basename(dir), Path.expand(dir)) do
      {:ok, pack}
    else
      {:error, reason} when is_binary(reason) ->
        {:error, Error.new(:invalid, "#{file}: #{reason}")}

      {:error, other} ->
        {:error, Error.new(:invalid, "#{file}: #{inspect(other)}")}
    end
  end

  defp read_yaml(file) do
    case YamlElixir.read_from_file(file) do
      {:ok, raw} -> {:ok, raw}
      {:error, err} -> {:error, "YAML does not parse: #{inspect(err)}"}
    end
  end

  defp unique(packs) do
    names = Enum.map(packs, & &1.name)

    if length(Enum.uniq(names)) == length(names),
      do: {:ok, Enum.sort_by(packs, & &1.name)},
      else: {:error, Error.new(:invalid, "two domain packs share a name")}
  end
end

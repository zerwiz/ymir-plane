defmodule Plane.Receipts do
  @moduledoc """
  Idempotent writes (plan 259 §15.2 row 3): a write carrying a request id is done once; the same id again returns
  the first receipt and does nothing. A write without a request id gets a fresh receipt each time.
  """
  use Ecto.Schema
  import Ecto.Query
  alias Plane.Repo

  @primary_key {:id, :string, autogenerate: false}
  schema "receipts" do
    field :request_id, :string
    field :action, :string
    field :target, :string
    field :by, :string
    field :response, :map
    field :at, :utc_datetime_usec
  end

  @doc """
  Run `fun` once per `(request_id, action)`. `fun` answers `{:ok, response_map}` or `{:error, ...}`; the receipt is
  stored only on success. Answers `{:ok, receipt, response, :new | :repeat}` or the error.
  """
  def once(request_id, action, target, by, fun) do
    if request_id in [nil, ""] do
      with {:ok, resp} <- fun.(), do: {:ok, store(nil, action, target, by, resp), resp, :new}
    else
      case Repo.one(
             from r in __MODULE__, where: r.request_id == ^request_id and r.action == ^action
           ) do
        %__MODULE__{} = r ->
          {:ok, r, r.response, :repeat}

        nil ->
          Repo.transaction(fn ->
            # A lock on the id keeps two racing sends from both acting.
            Repo.query!("select pg_advisory_xact_lock(hashtext($1))", [
              action <> ":" <> request_id
            ])

            case Repo.one(
                   from r in __MODULE__,
                     where: r.request_id == ^request_id and r.action == ^action
                 ) do
              %__MODULE__{} = r ->
                {r, r.response, :repeat}

              nil ->
                case fun.() do
                  {:ok, resp} -> {store(request_id, action, target, by, resp), resp, :new}
                  {:error, _} = e -> Repo.rollback(e)
                  other -> Repo.rollback({:error, other})
                end
            end
          end)
          |> case do
            {:ok, {r, resp, how}} -> {:ok, r, resp, how}
            {:error, {:error, _} = e} -> e
            {:error, e} -> {:error, e}
          end
      end
    end
  end

  defp store(request_id, action, target, by, resp) do
    Repo.insert!(%__MODULE__{
      id: "rcp_" <> (:crypto.strong_rand_bytes(6) |> Base.encode32(case: :lower, padding: false)),
      request_id: request_id || "none-" <> Integer.to_string(System.unique_integer([:positive])),
      action: action,
      target: target,
      by: by,
      response: Jason.decode!(Jason.encode!(resp)),
      at: DateTime.utc_now()
    })
  end

  def to_map(r), do: %{id: r.id, action: r.action, target: r.target, at: r.at}
end

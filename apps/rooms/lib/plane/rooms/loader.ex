defmodule Plane.Rooms.Loader do
  @moduledoc """
  Reads every room and writer from the home and records them (plan 259 §4). A broken room is refused by name with its
  reason, and the rest load. A room whose file is gone is marked removed and no longer fires; its threads stay.

  Writers: `<writers>/<id>.yaml` with `id`, `record`, and (phase 2) `command` and `proof`. One record has one
  writer, one writer belongs to one room; a second claim is refused by name.
  """
  use GenServer
  require Logger
  import Ecto.Query
  alias Plane.Repo
  alias Plane.Rooms.{Definition, Room, Writer}

  @every_s 60

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
  def reload, do: GenServer.call(__MODULE__, :reload, 60_000)
  def status, do: GenServer.call(__MODULE__, :status)

  @impl true
  def init(:ok) do
    send(self(), :load)
    {:ok, %{last: nil, refused: [], notes: []}}
  end

  @impl true
  def handle_info(:load, s) do
    s = do_load(s)

    Process.send_after(
      self(),
      :load,
      String.to_integer(System.get_env("PLANE_RELOAD_S", "#{@every_s}")) * 1000
    )

    {:noreply, s}
  end

  @impl true
  def handle_call(:reload, _from, s) do
    s = do_load(s)
    {:reply, Map.take(s, [:last, :refused, :notes]), s}
  end

  def handle_call(:status, _from, s), do: {:reply, Map.take(s, [:last, :refused, :notes]), s}

  defp do_load(s) do
    r = load_all()
    for {id, why} <- r.refused, do: Logger.warning("plane: room #{id} refused: #{why}")
    %{s | last: DateTime.utc_now(), refused: r.refused, notes: r.notes}
  rescue
    e ->
      Logger.error("plane: the loader failed: #{Exception.message(e)}")
      %{s | last: DateTime.utc_now(), refused: [{"*", Exception.message(e)}]}
  end

  @doc "Load everything once. Returns `%{loaded: [ids], refused: [{id, why}], removed: [ids], notes: [text]}`."
  def load_all(now \\ DateTime.utc_now()) do
    projects = Plane.Projects.all()
    seats = Plane.Seats.all()

    notes =
      [
        map_size(projects) == 0 &&
          "no project registry could be read; rooms' projects are not checked",
        map_size(seats) == 0 && "no fleet registry could be read; rooms' seats are not checked"
      ]
      |> Enum.filter(& &1)

    ctx = %{projects: projects, seats: seats}
    dirs = room_dirs()

    parsed = for dir <- dirs, do: {Path.basename(dir), Definition.parse(dir, ctx)}
    {writers, writer_refusals} = load_writers()

    {good, refused} =
      Enum.reduce(parsed, {[], []}, fn
        {_id, {:ok, d}}, {g, r} -> {[d | g], r}
        {id, {:error, why}}, {g, r} -> {g, [{id, why} | r]}
      end)

    # One writer per room, one room per writer.
    {good, claim_refusals} = claim_writers(Enum.reverse(good), writers)

    good = Enum.map(good, fn d -> %{d | writer_def: d.writer && writers[d.writer]} end)
    Enum.each(good, &upsert(&1, now))
    Enum.each(good, &bind_writer(&1, writers))

    present = Enum.map(good, & &1.id) ++ Enum.map(refused, &elem(&1, 0))

    {removed, _} =
      Repo.update_all(
        from(r in Room, where: r.id not in ^present and is_nil(r.removed_at), select: r.id),
        set: [removed_at: now]
      )
      |> then(fn {n, ids} -> {ids || [], n} end)

    %{
      loaded: Enum.map(good, & &1.id),
      refused: Enum.reverse(refused) ++ claim_refusals ++ writer_refusals,
      removed: removed,
      notes: notes
    }
  end

  defp room_dirs do
    dir = Plane.Home.rooms_dir()

    case File.ls(dir) do
      {:ok, names} ->
        names
        |> Enum.sort()
        |> Enum.map(&Path.join(dir, &1))
        |> Enum.filter(&File.regular?(Path.join(&1, "room.yaml")))

      _ ->
        []
    end
  end

  defp load_writers do
    dir = Plane.Home.writers_dir()

    files =
      case File.ls(dir) do
        {:ok, names} -> names |> Enum.filter(&String.ends_with?(&1, ".yaml")) |> Enum.sort()
        _ -> []
      end

    Enum.reduce(files, {%{}, []}, fn f, {ok, bad} ->
      id = Path.rootname(f)

      case YamlElixir.read_from_file(Path.join(dir, f)) do
        {:ok, %{"id" => ^id, "record" => rec} = w} when is_binary(rec) ->
          key = rec |> Plane.Home.expand() |> Path.expand()

          cond do
            (bad_proof = proof_problem(w["proof"])) != nil ->
              {ok, [{"writer:" <> id, bad_proof} | bad]}

            other = Enum.find_value(ok, fn {oid, x} -> x["record_key"] == key && oid end) ->
              {ok, [{"writer:" <> id, "record already claimed by writer #{other}"} | bad]}

            true ->
              {Map.put(ok, id, Map.put(w, "record_key", key)), bad}
          end

        {:ok, _} ->
          {ok, [{"writer:" <> id, "a writer needs id (equal to its file name) and record"} | bad]}

        {:error, e} ->
          {ok, [{"writer:" <> id, "not YAML: #{Exception.message(e)}"} | bad]}
      end
    end)
  end

  defp proof_problem(nil), do: nil

  defp proof_problem(list) when is_list(list) do
    Enum.find_value(list, fn
      %{} = m when map_size(m) == 1 ->
        [{k, _}] = Map.to_list(m)

        if k in Plane.Proofs.kinds(),
          do: nil,
          else: "unknown proof #{inspect(k)}; known: #{Enum.join(Plane.Proofs.kinds(), ", ")}"

      other ->
        "a proof is one `kind: value` pair, got #{inspect(other)}"
    end)
  end

  defp proof_problem(_), do: "proof must be a list"

  defp claim_writers(defs, writers) do
    Enum.reduce(defs, {[], [], %{}}, fn d, {good, bad, taken} ->
      cond do
        is_nil(d.writer) ->
          {[d | good], bad, taken}

        not Map.has_key?(writers, d.writer) ->
          {good, [{d.id, "writer #{d.writer} is not defined (or was refused)"} | bad], taken}

        Map.has_key?(taken, d.writer) ->
          {good, [{d.id, "writer #{d.writer} already belongs to room #{taken[d.writer]}"} | bad],
           taken}

        why = Plane.Shadow.writer_problem(d, writers[d.writer]) ->
          {good, [{d.id, why} | bad], taken}

        true ->
          {[d | good], bad, Map.put(taken, d.writer, d.id)}
      end
    end)
    |> then(fn {g, b, _} -> {Enum.reverse(g), Enum.reverse(b)} end)
  end

  defp upsert(%Definition{} = d, now) do
    stored = Definition.to_stored(d)

    case Repo.get(Room, d.id) do
      nil ->
        Repo.insert!(%Room{
          id: d.id,
          title: d.title,
          kind: d.kind,
          definition_hash: d.hash,
          definition: stored,
          project_id: d.project,
          seat: d.machine,
          next_due_at: d.schedule && Plane.Schedule.next_after(d.schedule, now)
        })

      %Room{} = r ->
        schedule_changed? = (r.definition || %{})["schedule"] != stored["schedule"]

        next =
          cond do
            is_nil(d.schedule) ->
              nil

            schedule_changed? or not is_nil(r.removed_at) or is_nil(r.next_due_at) ->
              Plane.Schedule.next_after(d.schedule, now)

            true ->
              r.next_due_at
          end

        r
        |> Ecto.Changeset.change(
          title: d.title,
          kind: d.kind,
          definition_hash: d.hash,
          definition: stored,
          project_id: d.project,
          seat: d.machine,
          next_due_at: next,
          removed_at: nil
        )
        |> Repo.update!()
    end
  end

  defp bind_writer(%Definition{writer: nil}, _), do: :ok

  defp bind_writer(%Definition{writer: wid, id: room_id}, writers) do
    w = writers[wid]

    # Free any old binding of this room or record first, so the unique indexes never trip mid-move.
    Repo.update_all(from(x in Writer, where: x.room_id == ^room_id and x.id != ^wid),
      set: [room_id: nil]
    )

    Repo.delete_all(from(x in Writer, where: x.record_key == ^w["record_key"] and x.id != ^wid))

    Repo.insert!(%Writer{id: wid, record_key: w["record_key"], room_id: room_id},
      on_conflict: {:replace, [:record_key, :room_id, :updated_at]},
      conflict_target: :id
    )
  end
end

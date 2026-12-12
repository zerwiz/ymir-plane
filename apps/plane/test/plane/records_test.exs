defmodule Plane.RecordsTest do
  @moduledoc "Plan 392 step 3: the house's records, read from their own doors, durable, never a third writer."
  use Plane.DataCase, async: false
  import Plug.Test
  alias Plane.Records

  setup do
    dir = Path.join(System.tmp_dir!(), "plane-records-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    door = Path.expand("../support/fake-records", __DIR__)
    System.put_env("FAKE_RECORDS", dir)

    Application.put_env(:plane, :record_doors, %{
      "jobs" => [door, "jobs"],
      "decisions" => [door, "decisions"],
      "prs" => [door, "prs"]
    })

    File.write!(Path.join(dir, "jobs"), """
    jobs[2]{job,piece,state,holder,assigned,after,owner,proof_or_refusal}:
      "film-1","cut","held","seat-a","seat-a","","seat-b",""
      "film-1","grade","open","","seat-b","cut","seat-b",""
    """)

    File.write!(
      Path.join(dir, "decisions"),
      ~s([{"id": "D-0001", "question": "Which feed?", "status": "open", "kind": "judgement", "recommend": "the mirror", "at": "2026-12-12T08:00:00Z"}])
    )

    File.write!(
      Path.join(dir, "prs"),
      ~s({"prs": [{"repo": "example-org/a", "pr": 7, "state": "green", "waits_on": "the operator", "title": "a change", "updated": "2026-12-12"}, {"repo": "example-org/b", "pr": 3, "state": "red", "waits_on": "a fix", "title": "b", "updated": "2026-12-11"}], "unread": []})
    )

    on_exit(fn ->
      System.delete_env("FAKE_RECORDS")
      Application.delete_env(:plane, :record_doors)
      File.rm_rf(dir)
    end)

    {:ok, dir: dir}
  end

  test "the three doors are read and kept; a second read is the same rows" do
    assert [{"jobs", :ok, _}, {"decisions", :ok, _}, {"prs", :ok, _}] = Records.read_all()

    assert [
             %{job: "film-1", piece: "cut", holder: "seat-a"},
             %{job: "film-1", piece: "grade", state: "open"}
           ] =
             Records.jobs()

    assert [%{id: "D-0001", status: "open", recommend: "the mirror"}] = Records.decisions()
    assert length(Records.prs()) == 2
    Records.read_all()

    assert length(Records.jobs()) == 2 and length(Records.decisions()) == 1 and
             length(Records.prs()) == 2
  end

  test "a PR that leaves the open list is kept as gone; one in a repository the door could not read is not",
       %{dir: dir} do
    Records.read_all()
    File.write!(Path.join(dir, "prs"), ~s({"prs": [], "unread": ["example-org/b"]}))
    Records.read("prs")
    by = Map.new(Records.prs(), &{&1.key, &1})
    refute by["example-org/a#7"].gone_at == nil
    assert by["example-org/b#3"].gone_at == nil
  end

  test "a door that fails is recorded as such, and what was read before stands", %{dir: dir} do
    Records.read_all()
    File.rm!(Path.join(dir, "decisions"))
    assert {"decisions", :error, why} = Records.read("decisions")
    assert why =~ "exit 1"
    assert [%{id: "D-0001"}] = Records.decisions()
    assert Enum.find(Records.last_reads(), &(&1.source == "decisions")).ok == false
  end

  test "an answered decision changes its row, not adds one", %{dir: dir} do
    Records.read("decisions")

    File.write!(
      Path.join(dir, "decisions"),
      ~s([{"id": "D-0001", "question": "Which feed?", "status": "answered", "answer": "the mirror", "at": "2026-12-12T08:00:00Z"}])
    )

    Records.read("decisions")
    assert [%{id: "D-0001", status: "answered", answer: "the mirror"}] = Records.decisions()
  end
end

defmodule Plane.BudgetsTest do
  use Plane.HomeCase
  import Plug.Test

  test "a heavy room is never placed on the heart; on a dev seat it loads with its budget", %{
    home: home
  } do
    command_room(
      home,
      "onheart",
      "0 * * * *",
      ~s(["true"]),
      "seat: { machine: seat-b, heavy: true }"
    )

    command_room(home, "nowhere", "0 * * * *", ~s(["true"]), "seat: { heavy: true }")

    command_room(
      home,
      "ondev",
      "0 * * * *",
      ~s(["true"]),
      "seat: { machine: seat-a, heavy: true, cpu: 150%, memory_max: 2G }"
    )

    r = Loader.load_all()
    refused = Map.new(r.refused)
    assert refused["onheart"] =~ "never placed on the heart"
    assert refused["nowhere"] =~ "must name its seat"
    assert r.loaded == ["ondev"]
    detail = Plane.Web.Wire.room_detail(Rooms.get("ondev"))
    assert detail.budget == %{memory_max: "2G", cpu_quota: "150%", timeout: 1800, heavy: true}
  end

  test "a runner's heartbeat tells the plane its seat's pressure; /seats shows every seat" do
    Plane.Work.heartbeat([], %{
      seat: "seat-a",
      busy: true,
      why: "900 MB of memory free",
      free_mb: 900,
      load_per_core: 0.3
    })

    c = conn(:get, "/api/v1/seats") |> Plane.Web.Router.call(Plane.Web.Router.init([]))
    %{"seats" => seats} = Jason.decode!(c.resp_body)
    a = Enum.find(seats, &(&1["name"] == "seat-a"))
    b = Enum.find(seats, &(&1["name"] == "seat-b"))

    assert {a["runner"], a["busy"], a["why"], a["roles"]} ==
             {"live", true, "900 MB of memory free", ["dev"]}

    assert {b["runner"], b["roles"]} == {"not_set", ["heart"]}
  end
end

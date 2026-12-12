defmodule Plane.RecordsApiTest do
  use Plane.DataCase, async: false
  import Plug.Test

  test "the records are read over the API, with when each door was last read" do
    Plane.Repo.insert_all("record_reads", [
      %{source: "prs", ok: true, rows: 0, detail: "0 open PRs", at: DateTime.utc_now()}
    ])

    c = conn(:get, "/api/v1/records/prs") |> Plane.Web.Router.call(Plane.Web.Router.init([]))

    assert %{"prs" => [], "reads" => [%{"source" => "prs", "ok" => true}]} =
             Jason.decode!(c.resp_body)

    c = conn(:get, "/api/v1/records") |> Plane.Web.Router.call(Plane.Web.Router.init([]))
    assert %{"reads" => [_]} = Jason.decode!(c.resp_body)
  end
end

defmodule Cos.CoreTest do
  # The pure core: the pack checks the contract lists, the item fold, decide, and controls.
  use ExUnit.Case, async: true

  alias Cos.Core.{Controls, Decide, Item, Pack}

  @base %{
    "name" => "demo",
    "version" => 1,
    "description" => "demo pack",
    "mode" => "enforce",
    "approvers" => ["owner"],
    "caps" => %{"max_attempts" => 2, "max_spend_usd" => 1},
    "intake" => %{"type" => "object", "properties" => %{"note" => %{"type" => "string"}}},
    "stations" => [
      %{"id" => "draft", "kind" => "agent", "prompt" => "reply to {{payload.note}}"},
      %{"id" => "approve", "kind" => "gate", "ask" => "ok?", "shows" => ["draft"]}
    ],
    "flow" => %{
      "start" => "draft",
      "transitions" => [
        %{"from" => "draft", "on" => "completed", "to" => "approve"},
        %{"from" => "approve", "on" => "approved", "to" => "done"},
        %{"from" => "approve", "on" => "rejected", "to" => "rejected"}
      ]
    }
  }

  @received %{
    type: "item.received",
    item_id: "i1",
    domain: "demo",
    station: "draft",
    payload: %{}
  }

  defp pack(overrides \\ %{}), do: Pack.parse(Map.merge(@base, overrides), "demo", "/x/demo")

  defp flow_pack(stations, transitions) do
    pack(%{"stations" => stations, "flow" => %{"start" => "a", "transitions" => transitions}})
  end

  test "the base pack is valid" do
    assert {:ok, %Pack{name: "demo", max_attempts: 2}} = pack()
  end

  test "a cycle in the flow is rejected" do
    stations = [
      %{"id" => "a", "kind" => "agent", "prompt" => "x"},
      %{"id" => "b", "kind" => "agent", "prompt" => "y"}
    ]

    transitions = [
      %{"from" => "a", "on" => "completed", "to" => "b"},
      %{"from" => "b", "on" => "completed", "to" => "a"}
    ]

    assert {:error, msg} = flow_pack(stations, transitions)
    assert msg =~ "cycle"
  end

  test "an unreachable station is rejected" do
    stations = [
      %{"id" => "a", "kind" => "agent", "prompt" => "x"},
      %{"id" => "orphan", "kind" => "agent", "prompt" => "y"}
    ]

    transitions = [
      %{"from" => "a", "on" => "completed", "to" => "done"},
      %{"from" => "orphan", "on" => "completed", "to" => "done"}
    ]

    assert {:error, msg} = flow_pack(stations, transitions)
    assert msg =~ "not reachable"
  end

  test "shows must name a station that precedes the gate" do
    stations = [
      %{"id" => "draft", "kind" => "agent", "prompt" => "x"},
      %{"id" => "approve", "kind" => "gate", "ask" => "ok?", "shows" => ["approve"]}
    ]

    transitions = [
      %{"from" => "draft", "on" => "completed", "to" => "approve"},
      %{"from" => "approve", "on" => "approved", "to" => "done"},
      %{"from" => "approve", "on" => "rejected", "to" => "rejected"}
    ]

    assert {:error, msg} =
             pack(%{
               "stations" => stations,
               "flow" => %{"start" => "draft", "transitions" => transitions}
             })

    assert msg =~ "does not precede"
  end

  test "a template may only reference intake fields" do
    stations = [
      %{"id" => "draft", "kind" => "agent", "prompt" => "{{payload.secret}}"},
      %{"id" => "approve", "kind" => "gate", "ask" => "ok?"}
    ]

    assert {:error, msg} = pack(%{"stations" => stations})
    assert msg =~ "not in the intake schema"
  end

  test "decide: a fresh item starts its first attempt" do
    {:ok, p} = pack()
    assert Decide.decide(Item.new(@received), p, nil) == {:start, "draft", 1}
  end

  test "decide: a kill denies before anything else" do
    {:ok, p} = pack()
    assert Decide.decide(Item.new(@received), p, "domain:demo") == {:denied, "domain:demo"}
  end

  test "decide: a stale running attempt is abandoned, then the cap fails the item" do
    {:ok, p} = pack()

    it =
      @received
      |> Item.new()
      |> Item.transition(%{type: "station.started", station: "draft", attempt: 1, payload: %{}})
      |> Item.transition(%{type: "station.failed", station: "draft", attempt: 1, payload: %{}})
      |> Item.transition(%{type: "station.started", station: "draft", attempt: 2, payload: %{}})

    assert Decide.decide(it, p, nil) == {:abandon, "draft", 2}

    it =
      Item.transition(it, %{type: "station.abandoned", station: "draft", attempt: 2, payload: %{}})

    assert Decide.decide(it, p, nil) == {:cap_failed, :attempts}
  end

  test "decide: spend at the cap fails the item before the next station" do
    {:ok, p} = pack()

    it =
      @received
      |> Item.new()
      |> Item.transition(%{type: "station.started", station: "draft", attempt: 1, payload: %{}})
      |> Item.transition(%{
        type: "station.completed",
        station: "draft",
        attempt: 1,
        payload: %{"output" => "x", "spend_usd" => 1.5}
      })

    assert Decide.decide(it, p, nil) == {:cap_failed, :spend}
  end

  test "controls: malformed rows make the whole set unreadable" do
    assert {:error, _} = Controls.parse_all([%{scope: "global", key: "mode", value: "banana"}])
    assert {:error, _} = Controls.parse_all([%{scope: "domain:x", key: "turbo", value: "on"}])
    assert {:error, _} = Controls.parse_all([%{scope: "nowhere", key: "kill", value: "on"}])
  end

  test "controls: the mode is the strictest of the pack default and applicable rows" do
    {:ok, rows} =
      Controls.parse_all([
        %{scope: "global", key: "mode", value: "log"},
        %{scope: "domain:other", key: "mode", value: "shadow"}
      ])

    assert Controls.effective(rows, :enforce, "demo", "i1").mode == :log
  end

  test "controls: an agent may tighten a mode but not relax it past the floor" do
    assert :ok = Controls.authorize(:agent, "mode", :shadow, :enforce)
    assert {:refused, _} = Controls.authorize(:agent, "mode", :enforce, :shadow)
    assert {:refused, _} = Controls.authorize(:agent, "kill", :off, :enforce)
    assert :ok = Controls.authorize(:agent, "kill", :on, :enforce)
  end
end

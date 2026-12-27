require "test_helper"
require "test_helpers/delivery_test_helper"

class WireTest < ActiveSupport::TestCase
  include DeliveryTestHelper

  setup do
    Event.delete_all
    @github, @shop = sources(:github), sources(:shop)
  end

  test "lines are the newest events first, of one source or of all" do
    older, newer = receive_event(@github), receive_event(@shop)

    assert_equal [ newer, older ], Wire.new.lines
    assert_equal [ older ], Wire.new(source: @github).lines
  end

  test "a range leaves the events of that time" do
    recent = receive_event(@github, at: 59.minutes.ago)
    older = receive_event(@github, at: 61.minutes.ago)

    assert_equal [ recent ], Wire.new(range: "hour").lines
    assert_equal [ older, recent ], Wire.new(range: "day").lines
    assert_equal [ older, recent ], Wire.new(range: "century").lines
  end

  test "attention leaves the events with a failed delivery, or with one that is tried again" do
    eng, deploys = connect(@github, "eng"), connect(@github, "deploys")
    failed = receive_event(@github, { eng => :delivered, deploys => :failed })
    retrying = receive_event(@github, { eng => :retrying })
    receive_event(@github, { eng => :delivered, deploys => :skipped })
    receive_event(@github, { eng => :queued })
    receive_event(@github)

    assert_equal [ retrying, failed ], Wire.new(attention: "1").lines
  end

  test "find looks in the body, in the name of the event, in what happened and in the name of the source" do
    push = receive_event(@github, body: '{"ref":"Refs/heads/100%_main"}', name: "push", what: "mina pushed to main")
    order = receive_event(@shop, body: '{"total":100}')

    { "refs/HEADS" => [ push ], "push" => [ push ], "Mina pushed" => [ push ], "SHOP" => [ order ], "100" => [ order, push ], "100%_m" => [ push ], "%" => [ push ], "nothing" => [], "  " => [ order, push ] }.each do |find, events|
      assert_equal events, Wire.new(find:).lines, find
    end
  end

  test "find takes a text as it reads, however its sender wrote it in JSON" do
    note = "Renée said \"hi\"\n\tat https://shop.example/x?a=1&b=2 😀"
    ascii = JSON.generate(note, ascii_only: true)
    ways = [ JSON.generate(note), note.to_json, ascii, ascii.gsub("/", "\\/") ]
    events = ways.map { |body| receive_event(@github, body:) }

    [ "renée", "RENÉE SAID", 'said "hi" at', "https://shop.example/x?a", "1&b", "2 😀" ].each do |find|
      assert_equal events.reverse, Wire.new(find:).lines, find
    end
    assert_empty Wire.new(find: "shop.*x").lines
  end

  test "find takes a Turkish İ for an i, and any space for a space" do
    note = "İstanbul, 山田　太郎, 10\u00a0000 €"
    ways = [ JSON.generate(note), JSON.generate(note, ascii_only: true) ]
    events = ways.map { |body| receive_event(@github, body:) }

    [ "istanbul", "İSTANBUL", "山田 太郎", "10 000 €" ].each do |find|
      assert_equal events.reverse, Wire.new(find:).lines, find
    end
  end

  test "find ignores the case of every script, in the body, in the names and in what happened" do
    event = receive_event(@github, body: '{"note":"ÉTÉ 決済"}', name: "ОПЛАТА", what: "ÀLEX pushed")

    [ "été 決", "оплата", "àlex" ].each { |find| assert_equal [ event ], Wire.new(find:).lines, find }
  end

  test "find leaves a body that is too large" do
    receive_event(@github, body: { note: "needle", rest: "a" * 64.kilobytes }.to_json)

    assert_empty Wire.new(find: "needle").lines
  end

  test "find looks at the newest events, and then leads to older ones" do
    stub_const(Wire, :SEARCHED, 3) do
      needle, second, * = Array.new(4) { |index| receive_event(@github, body: index.zero? ? '"needle"' : "1") }
      wire = Wire.new(find: "needle")

      assert_empty wire.lines
      assert_equal({ find: "needle", before: second.id }, wire.older)

      older = Wire.new(**wire.older)
      assert_equal [ needle ], older.lines
      assert_nil older.older
    end
  end

  test "older events come 50 at a time, and from 200 on a page of their own" do
    Event.insert_all!(Array.new(260) { { source_id: @github.id, headers: {}, body: "1" } })
    wires = [ Wire.new(source: @github) ]
    5.times { wires << Wire.new(source: @github, **wires.last.older.except(:source_id)) }
    ids = @github.events.order(id: :desc).ids

    assert_equal [ 50, 100, 150, 200, 50, 60 ], wires.map { it.lines.size }
    assert_equal({ source_id: @github.id, before: ids[199] }, wires[3].older)
    assert_equal ids.first(200), wires[3].lines.map(&:id)
    assert_equal ids.last(60), wires[5].lines.map(&:id)
    assert_nil wires[5].older
  end

  test "a page that someone reads still ends with its last event, and leaves out the newest when there are too many" do
    receive_event(@shop)
    first = receive_event(@github)
    fill = ->(count) { Event.insert_all!(Array.new(count) { { source_id: @github.id, headers: {}, body: "1" } }) }
    page = -> { Wire.new(source: @github).down_to(first.id) }

    fill.(9)
    assert_equal [ first, 50, nil ], [ page.call.lines.last, page.call.limit, page.call.before ]

    fill.(110)
    assert_equal [ first, 120, nil ], [ page.call.lines.last, page.call.lines.size, page.call.before ]

    fill.(130)
    ids = @github.events.order(:id).ids
    assert_equal ids.first(200), page.call.lines.map(&:id).reverse
    assert_equal({ source_id: @github.id, before: ids[200], limit: 200 }, page.call.with)
  end

  test "a page that someone reads keeps its last event when more arrive while it is read" do
    fill = -> { Event.insert_all!(Array.new(60) { { source_id: @github.id, headers: {}, body: "1" } }) }
    fill.call
    last = Event.minimum(:id)
    wire = Wire.new.down_to(last)
    fill.call

    assert_equal [ 60, last, nil ], [ wire.lines.size, wire.lines.last.id, wire.older ]
  end

  test "a page that someone reads keeps its filters and its length" do
    wire = Wire.new(source: @github, find: "a", range: "day", attention: "1", before: 9, limit: 100)

    assert_equal wire.with, wire.down_to(1).with
  end

  test "a page has at least 50 events and at most 200, whatever the address says" do
    assert_equal [ 50, 50, 50, 120, 200 ], [ nil, "0", "x", "120", "9" * 30 ].map { Wire.new(limit: it).limit }
    assert_nil Wire.new(before: "x").before
  end

  test "a line comes without its body when this is large, and never with the whole of it" do
    receive_event(@github, body: { type: "big", rest: "a" * 64.kilobytes }.to_json)
    line = Wire.new.lines.sole

    assert_equal [ "event", nil ], [ line.summary.title, line.described_body ]
    [ line, Event.shown.first ].product(%i[ body raw_body ]).each { |event, whole| assert_not event.has_attribute?(whole), whole }
  end

  test "sources have the number of their events, up to a limit, and whether they are connected" do
    connect(@shop)
    3.times { receive_event(@github) }

    stub_const(Wire, :COUNTED, 1) do
      assert_equal [ [ "github", 2, 0 ], [ "shop", 0, 1 ] ], Wire.sources.map { [ it.name, it.events_count, it.connections_count ] }
    end
  end

  test "the state of an event is the worst of its deliveries" do
    eng, deploys = connect(@github, "eng"), connect(@github, "deploys")

    {
      { eng => :delivered, deploys => :failed } => :failed, { eng => :failed, deploys => :retrying } => :failed,
      { eng => :retrying, deploys => :queued } => :retrying, { eng => :queued, deploys => :delivered } => :queued,
      { eng => :skipped, deploys => :delivered } => :delivered, { eng => :skipped } => :skipped, {} => nil
    }.each do |outcomes, state|
      event = receive_event(@github, outcomes)

      state ? assert_equal(state, event.reload.state) : assert_nil(event.reload.state)
    end
  end
end

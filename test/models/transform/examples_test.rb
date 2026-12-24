require "test_helper"

# Which events Input shows, and which of them postie runs first, in app/javascript/editor/examples.js.
class Transform::ExamplesTest < ActiveSupport::TestCase
  setup do
    @vm = Quickjs::VM.new
    @vm.import(%w[ begin all best rows show add untried ], from: Rails.root.join("app/javascript/editor/examples.js").read)
    @vm.eval_code(<<~JS)
      const event = (id) => ({ event: { id } })
      const ids = (events) => events.map((one) => one.event.id)
      const start = (topic, events, older = null) => begin([ { topic, older, events: events.map(event) } ])[0]
      const see = (group) => { const { first, more, kept } = rows(group); return [ ids(first), more, kept ? kept.event.id : null ] }
      const keep = (group, id) => { group.kept = group.events.find((one) => one.event.id === id); return group }
    JS
  end

  test "a kind shows its three newest events, and the one to keep in sight below the others" do
    assert_equal [ [ 9, 8, 7 ], true, nil ], js("see(start('push', [ 9, 8, 7, 6, 5 ]))")
    assert_equal [ [ 9, 8, 7 ], false, nil ], js("see(start('push', [ 9, 8, 7 ]))")
    assert_equal [ [ 9, 8, 7 ], true, 5 ], js("see(keep(start('push', [ 9, 8, 7, 6, 5 ]), 5))")
    assert_equal [ [ 9, 8, 7, 6 ], true, nil ], js("see(keep(start('push', [ 9, 8, 7, 6, 5 ]), 6))")
    assert_equal [ [ 9 ], true, 2 ], js("see(keep(start('push', [ 9, 2 ], 9), 2))"), "a person came for 2, and there are others in between"
    assert_equal [ [ 9, 8, 7, 6, 5 ], true, nil ], js("see(start(null, [ 9, 8, 7, 6, 5 ], 5))"), "events without a kind are all there"
  end

  test "older events come from what is here first, and then from the server, each once" do
    assert_equal [ nil, [ (18..30).to_a.reverse, true, nil ] ], js("(() => { const group = start('push', #{(1..30).to_a.reverse}); return [ show(group, 10), see(group) ] })()")
    assert_equal [ { "before" => 7, "count" => 8 }, [ [ 9, 8, 7, 6, 5, 4 ], false, nil ] ], js(<<~JS)
      (() => {
        const group = keep(start("push", [ 9, 8, 7, 4 ], 7), 4)
        group.shown = 1
        const query = show(group, 10)
        add(group, { events: [ 6, 5, 4 ].map(event), older: null })
        return [ query, see(group) ]
      })()
    JS
    assert_equal({ "before" => 9, "count" => 2 }, js("show(start('push', [ 9 ], 9))"))
    assert_nil js("show(start('push', [ 9 ]))")
  end

  test "the newest event that passes is the one to start with, however many newer ones do not" do
    events = "all(begin([ { topic: 'a', events: [ 9, 3 ].map(event) }, { topic: 'b', events: [ 8, 4, 2 ].map(event) } ]))"

    assert_equal [ 9, 8, 4, 3, 2 ], js("ids(#{events})")
    assert_equal 4, js("best(#{events}, ({ event }) => event.id < 5).event.id")
    assert_equal 9, js("best(#{events}, () => false).event.id")
  end

  test "code runs on every event, 50 at a time, on the selected one first and on none twice" do
    asked = js(<<~JS)
      (() => {
        const events = Array.from({ length: 120 }, (_, i) => event(120 - i)), results = [], asked = []
        for (let next = untried(events, results, "v1", events[70]); next.length; next = untried(events, results, "v1")) {
          asked.push(ids(next))
          for (const one of next) results[events.indexOf(one)] = { ranWith: "v1" }
        }
        return [ ...asked, ids(untried(events, results, "v2")) ]
      })()
    JS

    assert_equal [ 50, 50, 20, 50 ], asked.map(&:size)
    assert_equal 50, asked.first.first
    assert_equal (1..120).to_a, asked.first(3).flatten.sort
  end

  private
    def js(code) = JSON.parse(@vm.eval_code("JSON.stringify(#{code} ?? null)"))
end

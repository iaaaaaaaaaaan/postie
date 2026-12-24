// The events on which the editor tries a flow, by kind, and which of them Input shows. Nothing here needs a page, so
// test/models/transform/examples_test.rb runs it.
//
// A group is what Source::Examples gives for a kind, or for the events without one: its `topic`, its `events`, newest
// first, and `older`, the last event before a gap, or nothing when no other is left on the server. The editor adds how
// many it has `shown`, whether it is `open`, and the event that is `kept` in sight, also below the gap.

const OPEN = 3 // events of a kind at first
const AT_ONCE = 50 // events that the server runs code on, as in Destinations::PreviewsController

export function begin(groups) {
  return groups.map((group) => ({ ...group, shown: group.topic ? OPEN : unbroken(group).length }))
}

// All events that are here, newest first.
export function all(groups) {
  return groups.flatMap(({ events }) => events).sort(newestFirst)
}

// The newest of these events that passes, or else the newest.
export function best(events, passes) {
  return events.find(passes) || events[0]
}

// What Input shows of a group: the first events, whether there are more, and the kept one when it is not among the first.
export function rows(group) {
  const row = unbroken(group), kept = group.kept
  const first = row.slice(0, row[group.shown] === kept ? group.shown + 1 : group.shown)
  return { first, more: Boolean(group.older) || row.slice(first.length).some((event) => event !== kept), kept: first.includes(kept) ? undefined : kept }
}

// Shows up to so many events more, or up to the first three. Returns what the server has to give for that, or nothing.
export function show(group, more = 0) {
  group.shown += more
  const missing = group.shown - unbroken(group).length
  return missing > 0 && group.older ? { before: group.older, count: missing } : null
}

export function add(group, { events, older }) {
  const known = new Set(group.events.map(({ event }) => event.id))
  group.events = [ ...group.events, ...events.filter(({ event }) => !known.has(event.id)) ].sort(newestFirst)
  group.older = older
}

// The next events on which the server runs the code: `first`, if any, and those without a result of this version of it.
export function untried(events, results, version, ...first) {
  return [ ...new Set([ ...first, ...events.filter((_, i) => results[i]?.ranWith !== version) ]) ].slice(0, AT_ONCE)
}

// Without an event that a person came for, below a gap.
const unbroken = ({ events, older }) => (older ? events.filter(({ event }) => event.id >= older) : events)

const newestFirst = (a, b) => b.event.id - a.event.id

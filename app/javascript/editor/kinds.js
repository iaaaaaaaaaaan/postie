// What the editor says about kinds of event, as far as the events that it has tell. Nothing here needs a page, so
// test/models/transform/kinds_test.rb runs it. A group has the `topic` of its `events`, or none, and `missed` when the
// newest event is too large to be here. `holds` says whether an event passes a filter or takes a case.

// `stopped` gives the events that go through the connection now and no longer get past this filter.
export function passing(groups, holds, stopped) {
  const { words, one, all, none } = kindsWhere(groups, holds)
  const warns = none && stopped().length > 0
  return { text: `${words} ${one ? "passes" : "pass"}${warns ? " any more" : ""}`, title: `Of the events that Input has, this lets through: ${all}`, warns }
}

export function taking(groups, holds) {
  const { words, all } = kindsWhere(groups, holds)
  return { text: `takes ${words}`, title: `Of the events that Input has, this takes: ${all}` }
}

export function goes(groups, holds) {
  const { words, one } = kindsWhere(groups, holds)
  return `${words} ${one ? "goes" : "go"}`
}

// Which of the newest events are not here, or nothing.
export function tooLarge(groups) {
  const missed = groups.filter((group) => group.missed).map(({ topic }) => topic || (groups.length > 1 ? "event without a kind" : "event"))
  return missed.length > 0 && `The newest ${inWords(missed)} ${missed.length === 1 ? "is" : "are"} too large to show. The editor has room for events of up to 2 MB, and for 10 MB in all.`
}

// `one` is whether the words are about one thing, and `all` has every name.
function kindsWhere(groups, holds) {
  const kinds = groups.filter(({ events }) => events.length).map(({ topic, events }) => ({ topic, hits: events.filter(holds).length, of: events.length }))
  const inside = kinds.filter(({ hits }) => hits), outside = kinds.filter(({ hits }) => !hits)
  const whole = inside.every(({ hits, of }) => hits === of)
  const names = inside.map(({ topic, hits, of }) => `${hits < of ? "some " : ""}${topic || (kinds.length > 1 ? "other events" : "events")}`)
  const said = (words, one) => ({ words, one, all: names.join(", ") || "nothing", none: !inside.length })
  const complete = kinds.length === groups.length

  if (!inside.length) return said("nothing here", true)
  if (!outside.length && whole && !(kinds.length === 1 && kinds[0].topic)) return said("everything here", true)
  if (complete && whole && inside.length > 2 && outside.length < 3 && outside.every(({ topic }) => topic)) return said(`all but ${inWords(outside.map(({ topic }) => topic))}`, false)
  return said(inWords(names), whole && inside.length === 1 && Boolean(inside[0].topic))
}

// The first two of many names.
function inWords(names) {
  const [ first, second, ...more ] = names
  return names.length < 3 ? names.join(" and ") : `${first}, ${second} and ${more.length} more`
}

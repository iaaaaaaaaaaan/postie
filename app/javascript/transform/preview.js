// What the page on which a person changes a flow has to know of it. Like core.js, this is a classic script.
(function (root) {
  "use strict"

  const { FNS, list, read, text, value, whyNothing } = root.PostieCore
  const { deliver, destinations } = root.PostieEdges
  const MOST_SEEN = 100

  // `fields` are the values that the pills show, each in the first event that comes to its Send when the selected one
  // does not. `rules` are the values that the rules read, for the ones that the events have there.
  function preview(kind, transform, envelopes, selectedId, fields, rules, nonce) {
    const flow = JSON.parse(transform)
    const events = envelopes.map((envelope) => JSON.parse(envelope))
    const results = events.map((event) => deliver(kind, flow, event, nonce))
    const selected = indexToShow(events, results, selectedId)
    const samples = samplesOf(events, results, selected)

    return {
      outcomes: Object.fromEntries(events.map(({ event }, i) => [ event.id, outcomeOf(results[i]) ])),
      selected: selected < 0 ? null : detailsOf(kind, flow, events[selected], nonce),
      samples: Object.fromEntries(Object.entries(samples).map(([ step, { event } ]) => [ step, event.id ])),
      fields: fields.map((field) => valueOf(field, samples[field.step] ?? events[selected])),
      seen: rules.map((rule) => seenIn(events, rule))
    }
  }

  // The event that a person chose, or the newest that goes through, or the newest.
  function indexToShow(events, results, selectedId) {
    const chosen = events.findIndex(({ event }) => event.id === selectedId)
    if (chosen >= 0) return chosen

    const passing = results.findIndex(({ status }) => status !== "skip")
    return Math.max(passing, Math.min(0, events.length - 1))
  }

  function outcomeOf({ status, trace }) {
    const reached = Object.keys(trace.steps).filter((id) => trace.steps[id].reached)
    const passed = Object.keys(trace.steps).filter((id) => trace.steps[id].passed)
    return { status, reached, passed, cases: trace.cases }
  }

  function samplesOf(events, results, selected) {
    const samples = {}
    for (const i of [ selected, ...events.keys() ]) {
      for (const step of Object.keys(results[i]?.trace.steps ?? {})) samples[step] ??= events[i]
    }
    return samples
  }

  function detailsOf(kind, flow, event, nonce) {
    const result = deliver(kind, flow, event, nonce, { preview: true })
    const { status, message, payload, cut, shown, trace } = result

    return {
      id: event.event.id,
      status,
      message: status === "skip" ? whyNothing(flow, result) : message,
      payload,
      cut,
      pieces: payload?.text === undefined && !shown ? null : shown ?? destinations[kind].read(payload.text),
      stop: trace.stop,
      rules: { ...trace.preview?.rules, ...mapValues(trace.rules, (rule) => ({ ...rule, checked: true })) }
    }
  }

  const mapValues = (object, change) => Object.fromEntries(Object.entries(object).map(([ key, one ]) => [ key, change(one) ]))

  // The formats of a destination write markup, so a value is shown without them.
  function valueOf({ value: { path, fns }, list: listPath }, event) {
    if (!event) return null

    const scope = listPath == null ? event : list(read(event, listPath))[0]
    return value({ path, fns: fns.filter(({ fn }) => fn in FNS) }, scope, {}, event) ?? null
  }

  function seenIn(events, rule) {
    const values = events.map((event) => valueOf({ value: rule }, event))
    const texts = values.filter((one) => one !== null && typeof one !== "object").map(text)
    return [ ...new Set(texts) ].slice(0, MOST_SEEN)
  }

  function valuesIn(envelopes, fields) {
    const events = envelopes.map((envelope) => JSON.parse(envelope))
    return fields.map((field) => events.map((event) => valueOf(field, event)))
  }

  root.PostiePreview = { preview, valuesIn }
})(globalThis)

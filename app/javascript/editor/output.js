// The Output pane: what the flow does with the selected event, and what the destination would get, in
// the frame of its kind.
import { h, icon } from "editor/dom"
import { localTime } from "editor/model"

const STATUS = {
  send: { tone: "tone-success", icon: "check_circle", label: "Send" },
  skip: { tone: "tone-neutral", icon: "minus_circle", label: "Skip" },
  error: { tone: "tone-danger", icon: "x_circle", label: "Error" }
}

export class OutputPane {
  // The parts stay in the page, so a drawing keeps the place in a long output, and a screen reader hears a test's result.
  constructor(editor, element) {
    this.editor = editor
    this.header = h("header", { class: "editor-pane-header" })
    this.output = h("div", { class: "editor-scroll output", tabindex: "0", role: "region", "aria-label": "Output of the selected event" })
    this.test = h("div", { class: "output-test", role: "status" })
    element.replaceChildren(this.header, this.output, this.test)
  }

  render() {
    const { state, destination } = this.editor
    const count = (status) => state.results.filter((r) => r.status === status).length
    this.header.replaceChildren(...[
      h("h2", { class: "editor-pane-title", text: "Output" }),
      h("span", { class: "editor-pane-note", text: state.asking ? "Updating…" : destination.title }),
      h("span", { class: "flow-spacer" }),
      state.events.length ? h("span", { class: "output-summary" },
        h("span", { class: "badge tone-success", title: "Recent events the flow sends", text: `${count("send")} send` }),
        h("span", { class: "badge tone-neutral", title: "Recent events the flow skips", text: `${count("skip")} skip` }),
        h("span", { class: "badge tone-danger", title: "Recent events that fail", text: `${count("error")} error` })) : null ].filter(Boolean))
    this.output.setAttribute("aria-busy", String(state.asking))
    this.output.replaceChildren(...this.body())
    this.tell()
  }

  // A screen reader says whatever changes here, so only news does.
  tell() {
    const { testing, test } = this.editor.state
    const news = [ testing, test, test?.subject === this.editor.subject() ]
    if (this.told && news.every((part, i) => part === this.told[i])) return
    this.told = news
    this.test.replaceChildren(...this.tested())
  }

  // What the last Send test came to. It stays until the next one, and says when it is about something else.
  tested() {
    const { state, destination } = this.editor
    if (state.testing) return [ h("p", { class: "editor-muted", text: `Sending this event to ${destination.title}…` }) ]
    if (!state.test) return []
    const { status, title, text, answer, subject } = state.test
    return [ h("div", { class: `alert ${STATUS[status].tone}`, "data-test": status }, icon(STATUS[status].icon),
      h("div", { class: "output-test-text" },
        h("p", { class: "alert-title", text: title }),
        h("p", null, text, subject !== this.editor.subject() && h("span", { class: "editor-muted", text: " That was for an earlier version or another event." })),
        answer && h("pre", { class: "output-answer", tabindex: "0", text: answer }))) ]
  }

  body() {
    const { state, destination } = this.editor
    if (state.loading) return [ h("p", { class: "editor-note", text: "Loading the recent events…" }) ]
    if (state.failed) return [ h("p", { class: "editor-note", text: "postie could not load the recent events. Reload the page to try again." }) ]
    const input = this.editor.selectedEvent()
    if (!input) return [ h("p", { class: "editor-note", text: `When ${state.sourceName} receives an event, this shows what the flow does with it and ${destination.words.gets}.` }) ]

    const result = state.results[state.selected]
    if (state.unanswered) return [ h("p", { class: "editor-note", text: "postie could not run this. Reload the page to try again." }) ]
    if (!result) return [ h("p", { class: "editor-note", text: "Running the code…" }) ]
    const status = STATUS[result.status]
    const why = result.status === "send" ? destination.words.becomes : result.status === "skip" ? this.reason(result) : result.message
    const out = [
      h("div", { class: `alert ${status.tone} output-status`, "data-status": result.status }, icon(status.icon),
        h("div", null, h("p", { class: "alert-title", text: `${status.label} · ${this.editor.describe(input)} #${input.event.id}` }), h("p", { text: why })))
    ]
    if (result.status === "send") out.push(...this[destination.frame](result.payload, input))
    if (result.logs && result.logs.length) out.push(h("h3", { class: "output-title", text: "console.log" }), h("pre", { class: "output-payload", tabindex: "0", text: result.logs.join("\n") }))
    return out
  }

  // The request as the server would make it now: where it goes, its headers with the signature, and its body.
  request(payload, input) {
    const { state: { request }, destination, chosen } = this.editor
    if (!request || request.id !== input.event.id) return [ h("p", { class: "editor-note", text: "Preparing the request…" }) ]
    const [ method, ...url ] = request.request_line.split(" ")
    const body = pretty(request.request_body)
    return [
      h("h3", { class: "output-title", text: destination.words.preview }),
      h("div", { class: "output-request" },
        h("p", { class: "output-request-line" }, h("strong", { text: method }), ` ${url.join(" ")}`),
        h("dl", { class: "output-headers" }, Object.entries(request.request_headers).map(([ name, value ]) => h("div", null, h("dt", { text: `${name}:` }), h("dd", { text: value })))),
        h("pre", { class: "output-body", tabindex: "0", text: body }),
        h("p", { class: "editor-muted" }, "The endpoint can check ", h("code", { text: "webhook-signature" }), " with ", h("a", { href: chosen.dataset.editUrl, text: "the signing secret of this destination" }), ".",
          body !== request.request_body && " The body is laid out here for reading. The signature is of the body as postie sends it."))
    ]
  }

  // A message in a chat, and the exact JSON that postie would post.
  chat(payload, input) {
    const { words } = this.editor.destination
    return [
      h("h3", { class: "output-title", text: words.preview }),
      h("div", { class: "output-message" },
        h("span", { class: "output-avatar", "aria-hidden": "true", text: "p" }),
        h("div", null,
          h("p", { class: "output-message-head" }, h("strong", { text: "postie" }), h("span", { class: "output-app", text: "APP" }), h("time", { datetime: input.event.received_at, text: localTime(Date.parse(input.event.received_at) / 1000, { hour: "numeric", minute: "2-digit" }) })),
          h("p", { class: "output-message-body" }, this.preview(payload.text)))),
      h("h3", { class: "output-title" }, "Payload", h("span", { class: "editor-muted", text: "POST body" })),
      h("pre", { class: "output-payload", tabindex: "0", text: JSON.stringify(payload, null, 2) })
    ]
  }

  reason(result) {
    const stop = result.trace && result.trace.stop
    if (!stop) return "The code returned null, so postie sends nothing."
    if (stop.at === "filter") return "Skipped at Only continue if: the event does not match its rules, so postie sends nothing."
    if (stop.at === "case") return `The ${this.editor.flowPane.caseName(stop.step)} case took this event and has no Send, so postie sends nothing.`
    if (stop.at === "otherwise") return "No case matched, and Everything else has no Send, so postie sends nothing."
    return "The steps ended without a Send, so postie sends nothing."
  }

  // Markup as a reader sees it, built from text pieces: a webhook's text is never markup here.
  preview(markup) {
    return this.editor.destination.read(markup).map((piece) => {
      if (piece.t === "link" && /^https?:$/.test(safeProtocol(piece.href))) {
        return h("a", { href: piece.href, target: "_blank", rel: "noopener noreferrer nofollow", text: piece.text })
      }
      if (piece.t === "mention") return h("span", { class: "output-mention", text: piece.text })
      if (piece.t === "date") return h("time", { datetime: new Date(piece.at * 1000).toISOString(), title: piece.text, text: localTime(piece.at) })
      const text = piece.t === "link" ? piece.text : piece.text
      let element = document.createTextNode(text)
      if (piece.code) element = h("code", null, element)
      if (piece.strike) element = h("s", null, element)
      if (piece.italic) element = h("em", null, element)
      if (piece.bold) element = h("strong", null, element)
      return element
    })
  }
}

// A body that is JSON, with its fields on lines of their own. A very long one is cut, since nobody reads it here.
const SHOWN = 50_000
function pretty(body) {
  let text = body
  try { text = JSON.stringify(JSON.parse(body), null, 2) } catch { /* a text stays as it is */ }
  return text.length > SHOWN ? `${text.slice(0, SHOWN)}\n… and ${(text.length - SHOWN).toLocaleString("en-US")} more characters` : text
}

function safeProtocol(href) {
  try { return new URL(href).protocol } catch { return "" }
}

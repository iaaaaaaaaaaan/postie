// What is particular to a source or a destination. The core (core.js) knows none of it.
//
// A source is chosen per event by `match`. It names events in the editor (`describe`) and gives hints:
// the first message of a new connection and the fields to suggest cases on.
// A destination names the Send fields, adds formats (link, local time) and tokens (@here), turns an
// output into the payload it posts (`finalize`), and says how the editor talks about it (`words`) and
// shows it (`frame`). Its name here is the kind of its Ruby class, which sends the payload.
// Like core.js, this is a classic script that the browser and the server run as it is.
(function (root) {
  "use strict"

  const { text, seconds, segments, run, validate: coreValidate } = root.PostieCore
  const clean = (value) => text(value).replace(/[\u0001\u0002]/g, "")
  const web = (url) => /^https?:\/\//i.test(url)
  const pill = (path, ...fns) => ({ path, fns })

  // ---------- sources ----------

  const isObject = (value) => Boolean(value) && typeof value === "object" && !Array.isArray(value)
  const at = (value, ...path) => path.reduce((inner, key) => ((typeof key === "number" ? Array.isArray(inner) : isObject(inner)) ? inner[key] : undefined), value)
  const named = (parts) => parts.filter((part) => typeof part === "string" && part).join(" · ") || null

  const sources = {
    github: {
      title: "GitHub",
      match: (input) => typeof input.headers["x-github-event"] === "string",
      describe: (input) => {
        const kind = input.headers["x-github-event"]
        const action = input.body && typeof input.body.action === "string" ? input.body.action : null
        return action ? `${kind} · ${action}` : kind
      },
      hints: {
        starter: { format: "{event} by {user} in {repo}", values: { event: pill("headers.x-github-event"), user: pill("body.sender.login"), repo: pill("body.repository.full_name") } },
        cases: [ "headers.x-github-event", "body.action" ]
      }
    },
    stripe: {
      title: "Stripe",
      match: (input) => Boolean(input.body) && [ "event", "v2.core.event" ].includes(input.body.object),
      describe: (input) => (typeof input.body.type === "string" && input.body.type ? input.body.type : null),
      hints: {
        starter: { format: "Stripe {type} · {id}", values: { type: pill("body.type"), id: pill("body.id") } },
        cases: [ "body.type" ]
      }
    },
    shopify: {
      title: "Shopify",
      match: (input) => typeof input.headers["x-shopify-topic"] === "string",
      describe: (input) => {
        const topic = input.headers["x-shopify-topic"]
        return input.body && typeof input.body.name === "string" && input.body.name ? `${topic} · ${input.body.name}` : topic
      },
      hints: {
        starter: { format: "{topic} {name} · {total} {currency}", values: { topic: pill("headers.x-shopify-topic"), name: pill("body.name"), total: pill("body.total_price"), currency: pill("body.currency") } },
        cases: [ "headers.x-shopify-topic" ]
      }
    },
    trello: {
      title: "Trello",
      match: ({ body }) => typeof at(body, "action", "type") === "string" && isObject(at(body, "model")),
      describe: ({ body }) => named([ body.action.type, at(body, "action", "data", "card", "name") ]),
      hints: {
        starter: { format: "{who} {action} on {card}", values: { who: pill("body.action.memberCreator.fullName"), action: pill("body.action.type"), card: pill("body.action.data.card.name") } },
        cases: [ "body.action.type" ]
      }
    },
    dropbox: {
      title: "Dropbox",
      match: ({ body }) => Array.isArray(at(body, "list_folder", "accounts")),
      describe: ({ body }) => `files changed for ${body.list_folder.accounts.length} ${body.list_folder.accounts.length === 1 ? "account" : "accounts"}`,
      hints: {
        starter: { format: "Files changed in {source}", values: { source: pill("source.name") } },
        cases: []
      }
    },
    meta: {
      title: "Meta",
      match: ({ body }) => typeof at(body, "object") === "string" && Array.isArray(at(body, "entry")),
      describe: ({ body }) => named([ body.object, at(body, "entry", 0, "changes", 0, "field") ]),
      hints: {
        starter: { format: "{object} changed: {field}", values: { object: pill("body.object"), field: pill("body.entry.0.changes.0.field") } },
        cases: [ "body.object", "body.entry.0.changes.0.field" ]
      }
    },
    asana: {
      title: "Asana",
      match: ({ body }) => typeof at(body, "events", 0, "action") === "string" && isObject(at(body, "events", 0, "resource")),
      describe: ({ body }) => named([ at(body, "events", 0, "resource", "resource_type"), body.events[0].action ]),
      hints: {
        starter: { format: "A {type} was {action} in Asana", values: { type: pill("body.events.0.resource.resource_type"), action: pill("body.events.0.action") } },
        cases: [ "body.events.0.action", "body.events.0.resource.resource_type" ]
      }
    },
    sns: {
      title: "Amazon SNS",
      match: ({ headers }) => typeof headers["x-amz-sns-message-type"] === "string",
      describe: ({ headers, body }) => named([ at(body, "Subject") || headers["x-amz-sns-message-type"] ]),
      hints: {
        starter: { format: "{subject}: {message}", values: { subject: pill("body.Subject"), message: pill("body.Message") } },
        cases: [ "body.Subject", "body.TopicArn" ]
      }
    },
    twilio: {
      title: "Twilio",
      match: ({ body }) => typeof at(body, "AccountSid") === "string" && [ body.MessageSid, body.CallSid ].some((sid) => typeof sid === "string"),
      describe: ({ body }) => named([ typeof body.From === "string" ? `${body.MessageSid ? "SMS" : "Call"} from ${body.From}` : null, body.MessageStatus ]),
      hints: {
        starter: { format: "SMS from {from}: {text}", values: { from: pill("body.From"), text: pill("body.Body") } },
        cases: [ "body.MessageStatus" ]
      }
    },
    uptime: {
      title: "Uptime check",
      match: (input) => Boolean(input.body) && typeof input.body.monitor === "string" && [ "down", "up" ].includes(input.body.status),
      describe: (input) => `${input.body.monitor} · ${input.body.status}`,
      hints: {
        starter: { format: "{monitor} is {status}", values: { monitor: pill("body.monitor"), status: pill("body.status") } },
        cases: [ "body.status" ]
      }
    },
    generic: {
      title: "Webhook",
      match: () => true,
      describe: () => null,
      hints: {
        starter: { format: "New event from *{source}*: {view}", values: { source: pill("source.name"), view: pill("event.url", { fn: "link", url: pill("event.url"), text: "View" }) } },
        cases: []
      }
    }
  }
  const sourceOf = (input) => Object.values(sources).find((source) => source.match(input))

  // ---------- destinations ----------

  // Slack's helpers write Slack markup inside a marker that carries this run's nonce. finalize escapes
  // & < > in all the text and turns back only this run's markers, so text from a webhook (a commit
  // message with <!here>, say) can never become markup.
  const slackMark = (nonce, markup) => "\u0001" + nonce + ":" + markup + "\u0002"
  const slackEscape = (value) => clean(value).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
  const utc = (at) => new Date(at * 1000).toISOString().slice(0, 16).replace("T", " ") + " UTC"

  function slackHelpers(nonce) {
    return {
      link(url, label) {
        const href = clean(url).trim(), shown = clean(label)
        if (!web(href)) return shown || href
        return slackMark(nonce, "<" + slackEscape(href).replace(/\|/g, "%7C") + (shown ? "|" + slackEscape(shown) : "") + ">")
      },
      mention(who) {
        return slackMark(nonce, `<!${who}>`)
      },
      date(value) {
        const at = seconds(value)
        return at == null ? clean(value) : slackMark(nonce, `<!date^${at}^{date_short_pretty} at {time}|${utc(at)}>`)
      }
    }
  }

  const shortPath = (path) => segments(path).filter((key, i) => !(i === 0 && (key === "body" || key === "headers"))).join(".") || "the item"

  const slack = {
    title: "Slack",
    words: {
      gets: "the message Slack would get", becomes: "postie would post this to Slack.", send: "Post a message, which ends the run.",
      part: "message", preview: "Slack preview", returns: '{ text: "…" }'
    },
    helper: "slack", // the name of its helpers in JavaScript, and what they are called with
    calls: [ "slack.link(url, label)", 'slack.mention("here")', "slack.date(value)" ],
    frame: "chat",
    fields: [ { name: "text", required: true } ],
    // `offer` is what the editor suggests for a value, from its type and the URLs near it. `js` writes the
    // format as code (codegen.js).
    fns: {
      localTime: {
        title: "Local time", short: "local time", out: "text", on: [ "date" ], args: {},
        label: () => "Reader's local time",
        offer: ({ date }) => date && { title: "Each reader's local time" },
        run: (v, f, ctx) => ctx.helpers.date(v),
        js: (x) => `slack.date(${x.code})`
      },
      link: {
        title: "Link", short: "link", out: "text", on: [ "text", "number" ], args: { url: "value", text: "text" }, optional: [ "text" ],
        label: (f) => `Link to ${shortPath(f.url.path)}${f.text ? `, shown as "${f.text}"` : ""}`,
        offer: ({ type, urls, name }) => (type === "text" || type === "number") && urls.length > 0 && { title: `Link to ${name(urls[0])}`, args: { url: { path: urls[0], fns: [] } } },
        run: (v, f, ctx, scope) => ctx.helpers.link(ctx.value(f.url, scope), f.text ? f.text : v),
        js: (x, f, value) => `slack.link(${value(f.url)}, ${f.text ? JSON.stringify(f.text) : x.code})`
      }
    },
    tokens: {
      here: { label: "@here", hint: "Notifies everyone active in the channel", run: (ctx) => ctx.helpers.mention("here"), js: 'slack.mention("here")' },
      channel: { label: "@channel", hint: "Notifies everyone in the channel", run: (ctx) => ctx.helpers.mention("channel"), js: 'slack.mention("channel")' }
    },
    helpers: slackHelpers,

    finalize(output, nonce) {
      const pattern = new RegExp("\u0001" + nonce + ":([^\u0001\u0002]*)\u0002|[&<>\u0001\u0002]", "g")
      const escapes = { "&": "&amp;", "<": "&lt;", ">": "&gt;" }
      const more = Object.keys(output).filter((name) => name !== "text")
      if (more.length) return { error: `Slack takes text. Remove ${more.join(", ")}.` }
      const out = text(output.text).replace(pattern, (match, markup) => (markup !== undefined ? markup : escapes[match] || ""))
      if (out.trim() === "") return { error: "Slack needs text, and the text is empty." }
      if (out.length > 40000) return { error: "Slack takes at most 40,000 characters." }
      return { payload: { text: out } }
    },

    // Its markup as a reader would see it, in pieces the editor turns into elements:
    // { t: "text", text, bold?, italic?, strike?, code? } | { t: "link", href, text } | { t: "mention", text } | { t: "date", at, text }
    read(markup) {
      const decode = (s) => s.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&")
      const pieces = []
      const styled = (s) => {
        const pattern = /(^|[\s(])([*_~])([^*_~\n]+)\2(?=$|[\s).,!?:;])|`([^`\n]+)`/g
        let at = 0, match
        while ((match = pattern.exec(s))) {
          const start = match.index + (match[1] || "").length
          if (start > at) pieces.push({ t: "text", text: s.slice(at, start) })
          if (match[4] !== undefined) pieces.push({ t: "text", text: match[4], code: true })
          else pieces.push({ t: "text", text: match[3], bold: match[2] === "*", italic: match[2] === "_", strike: match[2] === "~" })
          at = pattern.lastIndex
        }
        if (at < s.length) pieces.push({ t: "text", text: s.slice(at) })
      }
      const token = (body) => {
        const date = /^!date\^(-?\d+)\^[^|]*\|(.*)$/.exec(body)
        if (date) return pieces.push({ t: "date", at: Number(date[1]), text: decode(date[2]) })
        if (/^[!@]/.test(body)) return pieces.push({ t: "mention", text: "@" + decode(body.slice(1).split("|")[0]) })
        const [ url, label ] = body.split("|")
        const href = decode(url)
        if (web(href)) return pieces.push({ t: "link", href, text: decode(label === undefined ? url : label) })
        styled(decode(body))
      }
      markup.split(/<([^<>]*)>/).forEach((part, k) => (k % 2 ? token(part) : styled(decode(part))))
      return pieces
    }
  }

  // Any URL that takes a request. A connection forwards the body of the event, until its flow says
  // otherwise. Only JavaScript sets the fields with `code`. What is checked here is checked again
  // where the request is made, in the Ruby class.
  const METHODS = [ "POST", "PUT", "PATCH", "DELETE" ]
  const http = {
    title: "HTTP endpoint",
    words: {
      gets: "the request the endpoint would get", becomes: "This event becomes the request below.", send: "Send a request, which ends the run.",
      part: "body", preview: "Request", returns: "{ body }"
    },
    calls: [],
    frame: "request",
    fields: [ { name: "body", required: true }, { name: "method", code: true }, { name: "path", code: true }, { name: "headers", code: true } ],
    fns: {},
    tokens: {},
    helpers: () => ({}),
    starter: { format: "{body}", values: { body: pill("body") } },

    finalize(output) {
      const more = Object.keys(output).filter((name) => !http.fields.some((f) => f.name === name))
      if (more.length) return { error: `An endpoint takes a body, a method, a path and headers. Remove ${more.join(", ")}.` }

      // A text goes as it is, and as JSON when it reads as JSON. Anything else is written as JSON.
      const { body } = output
      if (body == null || (typeof body === "string" && body.trim() === "")) return { error: "The body is empty." }

      const payload = { body }
      if (output.method != null) {
        payload.method = text(output.method).trim().toUpperCase()
        if (!METHODS.includes(payload.method)) return { error: "The method is POST, PUT, PATCH or DELETE." }
      }
      if (output.path != null) {
        payload.path = text(output.path).trim()
        if (/\s|^\w+:/.test(payload.path)) return { error: "The path goes under the endpoint URL, like /orders/42." }
      }
      if (output.headers != null) {
        if (typeof output.headers !== "object" || Array.isArray(output.headers)) return { error: "Headers are an object of names and values." }
        payload.headers = {}
        for (const name of Object.keys(output.headers)) payload.headers[name.toLowerCase()] = text(output.headers[name])
      }
      return { payload }
    }
  }

  const destinations = { slack, http }
  for (const [ name, d ] of Object.entries(destinations)) {
    d.name = name
    d.main = d.fields.find((f) => f.required).name
  }

  // The first flow of a new connection: one Send with the starter of the destination, or the source's message.
  function starter(destination, source) {
    const { format, values } = destinations[destination].starter || source.hints.starter
    const parts = []
    for (const piece of format.split(/(\{\w+\})/)) {
      const name = /^\{(\w+)\}$/.exec(piece)
      if (name && values[name[1]]) parts.push({ t: "value", value: JSON.parse(JSON.stringify(values[name[1]])) })
      else if (piece) parts.push({ t: "text", text: piece })
    }
    return { mode: "visual", steps: [ { id: "s1", type: "send", fields: { [destinations[destination].main]: parts } } ] }
  }

  // ---------- running ----------

  function edge(name, nonce) {
    const d = destinations[name]
    return { name, title: d.title, fields: d.fields, fns: d.fns, tokens: d.tokens, helpers: d.helpers(nonce), helper: d.helper, returns: d.words.returns }
  }

  // PostieCode (code.js) is only on the server.
  const isCode = (transform) => transform != null && transform.mode === "javascript"

  function validate(name, transform) {
    const e = edge(name, "")
    return coreValidate(transform, e) || (isCode(transform) ? root.PostieCode.fault(transform, e) : null)
  }

  // One event through a transform to the payload the destination would post.
  function deliver(name, transform, input, nonce, options) {
    const e = edge(name, nonce)
    const result = isCode(transform) ? root.PostieCode.run(transform, input, e) : run(transform, input, e, options)
    if (result.status !== "send") return result
    const done = destinations[name].finalize(result.output, nonce)
    if (done.error) return Object.assign({}, result, { status: "error", message: done.error, step: result.trace && result.trace.stop.step })
    return Object.assign({}, result, { payload: done.payload })
  }

  root.PostieEdges = { sources, sourceOf, destinations, starter, edge, validate, deliver, shortPath }
})(globalThis)

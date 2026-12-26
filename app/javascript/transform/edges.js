// What is particular to a source or a destination. The core (core.js) knows none of it.
//
// A source is chosen per event by `match`. It names events in the editor (`describe`), gives hints, which are
// the first message of a new connection and the fields to suggest cases on, and says whose handles its values
// are (`people`), where they are always of one kind.
// A destination names the Send fields, adds formats (link, local time, mention) and tokens (@here), turns
// an output into the payload it posts (`finalize`), and says how the editor talks about it (`words`) and
// shows it (`frame`). Its `bundle` makes one message of a burst of events, or says why it cannot. Its name here
// is the kind of its Ruby class, which sends the payload.
// Like core.js, this is a classic script that the browser and the server run as it is.
(function (root) {
  "use strict"

  const { text, andMore, seconds, segments, run, validate: coreValidate } = root.PostieCore
  const RichText = root.PostieRichText, { MOST, say, utc } = RichText
  const clean = (value) => text(value).replace(/[\u0001\u0002]/g, "")
  const web = (url) => /^https?:\/\//i.test(url)
  const pill = (path, ...fns) => ({ path, fns })

  // ---------- sources ----------

  const sources = {
    github: {
      title: "GitHub",
      match: (input) => typeof input.headers["x-github-event"] === "string",
      describe: (input) => {
        const kind = input.headers["x-github-event"]
        const action = input.body && typeof input.body.action === "string" ? input.body.action : null
        return action ? `${kind} · ${action}` : kind
      },
      people: { kind: "github", called: "GitHub login" },
      hints: {
        starter: { format: "{event} by {user} in {repo}", values: { event: pill("headers.x-github-event"), user: pill("body.sender.login"), repo: pill("body.repository.full_name") } },
        cases: [ "headers.x-github-event", "body.action" ]
      }
    },
    sns: {
      title: "Amazon SNS",
      match: ({ headers }) => typeof headers["x-amz-sns-message-type"] === "string",
      describe: ({ headers, body }) => {
        const name = body?.Subject || headers["x-amz-sns-message-type"]
        return typeof name === "string" ? name : null
      },
      hints: {
        starter: { format: "{subject}: {message}", values: { subject: pill("body.Subject"), message: pill("body.Message") } },
        cases: [ "body.Subject", "body.TopicArn" ]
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

  const shortPath = (path) => segments(path).filter((key, i) => !(i === 0 && (key === "body" || key === "headers"))).join(".") || "the item"

  // What every kind that takes a message offers for a value, so a flow that moves between them loses none.
  // `offer` is what the editor suggests for a value, from its type and the URLs near it. `js` writes the
  // format as code (codegen.js), with the name of the kind's helpers.
  function formats(title, { localTime, mentions }) {
    return {
      localTime: {
        title: "Local time", short: "local time", out: "text", on: [ "date" ], args: {},
        label: () => (localTime ? "Reader's local time" : `Time in UTC, since ${title} has no local time`),
        offer: ({ date }) => localTime && date && { title: "Each reader's local time" },
        run: (v, f, ctx) => ctx.helpers.date(v),
        js: (x, f, value, helper) => `${helper}.date(${x.code})`
      },
      link: {
        title: "Link", short: "link", out: "text", on: [ "text", "number" ], args: { url: "value", text: "text" }, optional: [ "text" ],
        label: (f) => `Link to ${shortPath(f.url.path)}${f.text ? `, shown as "${f.text}"` : ""}`,
        offer: ({ type, urls, name }) => (type === "text" || type === "number") && urls.length > 0 && { title: `Link to ${name(urls[0])}`, args: { url: { path: urls[0], fns: [] } } },
        run: (v, f, ctx, scope) => ctx.helpers.link(ctx.value(f.url, scope), f.text ? f.text : v),
        js: (x, f, value, helper) => `${helper}.link(${value(f.url)}, ${f.text ? JSON.stringify(f.text) : x.code})`
      },
      person: {
        title: "Mention in chat", short: "mention", out: "text", on: [ "text", "number" ], args: {},
        label: () => "Mention in chat",
        offer: ({ type }) => mentions && (type === "text" || type === "number") && { title: "Mention in chat" },
        run: (v, f, ctx) => ctx.helpers.person(v),
        js: (x, f, value, helper) => `${helper}.person(${x.code})`
      }
    }
  }

  // What the editor and an error say about a kind that takes a message.
  const wordsOf = (title) => ({
    gets: `the message ${title} would get`, becomes: `postie would post this to ${title}.`, send: "Post a message, which ends the run.",
    part: "message", preview: `${title} preview`, returns: '{ text: "…" }'
  })
  const TEXT = { name: "text", label: "Text", required: true }
  const grouped = (n) => String(n).replace(/\B(?=(\d{3})+$)/g, ",")
  const limitOf = ({ title, most }) => `${title} takes at most ${grouped(most)} characters`

  const tooLong = (limit) => ({ error: `The message is too long. ${limitOf(limit)}, and First characters shortens a long value.` })

  // What goes out of a chat message whose `size` is over the limit: its start, and in `cut` why. Or an error, where whom
  // it mentions leave no room for that. `message` makes the payload of pieces, with the size that counts.
  function shortened(pieces, message, limit, size) {
    const whole = size === Infinity ? `more than ${grouped(MOST)}` : grouped(size)
    // Whom the rest mentions takes room of the start, and so does markup that counts only where two pieces meet.
    for (let most = limit.most, done; most > 0; most -= done.size - limit.most) {
      done = message(RichText.beginning(pieces, most, (some) => message(some).size))
      if (done.size <= limit.most) return { ...done, cut: `${limitOf(limit)}, so the end is cut. The whole message has ${whole}.` }
    }
    return tooLong(limit)
  }

  // Slack's helpers write Slack markup inside a marker that carries this run's nonce. finalize escapes
  // & < > in all the text and turns back only this run's markers, so text from a webhook (a commit
  // message with <!here>, say) can never become markup.
  const slackMark = (nonce, markup) => "\u0001" + nonce + ":" + markup + "\u0002"
  const slackEscape = (value) => clean(value).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")

  // The markup of the pieces that `read` gives.
  const SLACK = {
    text: (piece) => slackEscape(piece.text),
    link: ({ href, text: label }) => `<${slackEscape(href).replace(/\|/g, "%7C")}${label === href ? "" : `|${slackEscape(label)}`}>`,
    date: ({ at, text: fallback }) => `<!date^${at}^{date_short_pretty} at {time}|${slackEscape(fallback)}>`,
    mention: ({ id }) => `<${/^[UW][A-Z0-9]+$/.test(id) ? "@" : "!"}${slackEscape(id)}>`,
    code: (string) => (/[`\n]/.test(string) ? `\`\`\`${slackEscape(string)}\`\`\`` : `\`${slackEscape(string)}\``),
    bold: [ "*" ], italic: [ "_" ], strike: [ "~" ]
  }

  function slackHelpers(nonce, find) {
    return {
      text: clean, // what the other kinds need around a value, so that code moved from them still runs
      link(url, label) {
        const href = clean(url).trim(), shown = clean(label)
        if (!web(href)) return shown || href
        return slackMark(nonce, "<" + slackEscape(href).replace(/\|/g, "%7C") + (shown ? "|" + slackEscape(shown) : "") + ">")
      },
      mention(who) {
        return slackMark(nonce, `<!${who}>`)
      },
      person(value) {
        const name = clean(value).trim(), id = find(name)
        return id == null ? name : slackMark(nonce, `<@${id}>`)
      },
      date(value) {
        const at = seconds(value)
        return at == null ? clean(value) : slackMark(nonce, `<!date^${at}^{date_short_pretty} at {time}|${utc(at)}>`)
      }
    }
  }

  // The start of a text that is far too long, with its code closed, and whom all of it mentions.
  function slackStart(string, nonce) {
    const start = string.slice(0, 2 * MOST), mentions = string.match(new RegExp(`\u0001${nonce}:<(?:@|!(?!date))[^\u0001\u0002]*\u0002`, "g")) || []
    return start + (start.split("```").length % 2 ? "" : "```") + mentions.join("")
  }

  const slack = {
    title: "Slack",
    words: wordsOf("Slack"),
    helper: "slack", // the name of its helpers in JavaScript, and what they are called with
    calls: [ "slack.link(url, label)", 'slack.mention("here")', "slack.person(login)", "slack.date(value)" ],
    frame: "chat",
    mentions: "Slack member ID", // what Users calls the id that it mentions people by
    fields: [ TEXT ],
    fns: formats("Slack", { localTime: true, mentions: true }),
    tokens: {
      here: { label: "@here", hint: "Notifies everyone active in the channel", run: (ctx) => ctx.helpers.mention("here"), js: 'slack.mention("here")' },
      channel: { label: "@channel", hint: "Notifies everyone in the channel", run: (ctx) => ctx.helpers.mention("channel"), js: 'slack.mention("channel")' }
    },
    helpers: slackHelpers,

    // Slack makes several messages of a text with more than about 4,000 characters, where code and styles break, and drops the
    // end of a very long one without a word. https://docs.slack.dev/reference/methods/chat.postMessage#truncating
    bundle: {
      most: 4000,
      message(pieces) {
        const string = RichText.write(pieces, SLACK)
        return { payload: { text: string }, size: string.length }
      }
    },

    finalize(output, nonce) {
      const pattern = new RegExp("\u0001" + nonce + ":([^\u0001\u0002]*)\u0002|[&<>\u0001\u0002]", "g")
      const escapes = { "&": "&amp;", "<": "&lt;", ">": "&gt;" }
      const more = Object.keys(output).filter((name) => name !== "text")
      if (more.length) return { error: `Slack takes text. Remove ${more.join(", ")}.` }
      const string = text(output.text), whole = string.length <= 2 * MOST
      const out = (whole ? string : slackStart(string, nonce)).replace(pattern, (match, markup) => (markup !== undefined ? markup : escapes[match] || ""))
      if (out.trim() === "") return { error: "Slack needs text, and the text is empty." }
      const size = whole ? out.length : Infinity, { most, message } = slack.bundle
      return size > most ? shortened(slack.read(out), message, { title: "Slack", most }, size) : { payload: { text: out } }
    },

    // Its markup as a reader would see it, in pieces the editor turns into elements:
    // { t: "text", text, bold?, italic?, strike?, code? } | { t: "link", href, text } | { t: "mention", text } | { t: "date", at, text }
    read(markup) {
      const decode = (s) => s.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&")
      const token = (body) => {
        const date = /^!date\^(-?\d+)\^[^|]*\|(.*)$/.exec(body)
        if (date) return { t: "date", at: Number(date[1]), text: decode(date[2]) }
        if (/^[!@]/.test(body)) {
          const id = decode(body.slice(1).split("|")[0])
          return { t: "mention", id, text: `@${id}` }
        }
        const [ url, ...label ] = body.split("|")
        const href = decode(url)
        return web(href) ? { t: "link", href, text: decode(label.length ? label.join("|") : url) } : { t: "text", text: decode(body) }
      }
      const pieces = [], tokens = [ ...markup.matchAll(/<([^<>]*)>/g) ].map((match) => token(match[1]))
      const string = decode(markup.replace(/<[^<>]*>/g, "\u0001")) // where a token is, while the typed styles are read
      const add = (typed, style) => typed.split("\u0001").forEach((part, k) => {
        if (k) pieces.push({ ...tokens.shift(), ...style })
        if (part) pieces.push({ t: "text", text: part, ...style })
      })
      // Code ends at a token, since a stray ` before a mention and one after it would make a plain text of the mention.
      const pattern = /```([^\u0001]+?)```|`([^`\n\u0001]+)`|(^|[\s(])([*_~])(?!\s)((?:(?!\4)[^\n])*(?!\4)\S)\4(?=$|[\s).,!?:;])/g
      let at = 0
      for (let match = pattern.exec(string); match; match = pattern.exec(string)) {
        const [ , block, code = block, before = "", mark, styled ] = match
        add(string.slice(at, match.index + before.length))
        if (code) pieces.push({ t: "text", text: code, code: true })
        else add(styled, { bold: mark === "*", italic: mark === "_", strike: mark === "~" })
        at = pattern.lastIndex
      }
      add(string.slice(at))
      return pieces
    }
  }

  // ---------- Discord and mail ----------

  // A kind whose `body` makes the payload of the pieces of its text (rich_text.js), and says the size that counts
  // against `most`. A `heading` is one line over the text, where typed styles say nothing.
  function messenger({ title, helper, body, most, frame = "chat", localTime = false, mentions, heading, ...kind }) {
    const fields = [ heading, TEXT ].filter(Boolean), limit = { title, most }
    const message = (pieces, head) => ({ shown: head ? [ { t: "text", text: `${head}\n`, bold: true }, ...pieces ] : pieces, ...body(pieces, head) })
    return {
      title, helper, fields, heading: heading && heading.name, mentions, words: wordsOf(title), frame, tokens: {},
      calls: [ "text(value)", "link(url, label)", ...(mentions ? [ "person(login)" ] : []), "date(value)" ].map((call) => `${helper}.${call}`),
      fns: formats(title, { localTime, mentions: Boolean(mentions) }),
      literal: true,
      helpers: RichText.helpers,
      read: (markup) => [ JSON.parse(markup) ],
      finalize(output, nonce) {
        const names = fields.map((field) => field.name), more = Object.keys(output).filter((name) => !names.includes(name))
        if (more.length) return { error: `${title} takes ${names.join(" and ")}. Remove ${more.join(", ")}.` }
        const { pieces, whole } = RichText.parse(output.text, nonce, most)
        if (RichText.visible(pieces).trim() === "") return { error: `${title} needs text, and the text is empty.` }
        const head = heading && RichText.visible(RichText.parse(output[heading.name], nonce).pieces).replace(/\s+/g, " ").trim()
        const done = whole ? message(pieces, head) : { size: Infinity }
        if (done.size <= most) return done
        return frame === "chat" ? shortened(pieces, message, limit, done.size) : tooLong(limit)
      },
      bundle: { most, message },
      ...kind
    }
  }

  // A backslash before every character that Discord could read. A line that starts like a heading, a quote or a list starts
  // with something else, and a link after a ! would be an image.
  const JOINER = "\u2060" // shows nothing, and keeps the characters around it from being read together
  const discordText = (string) => string.replace(/[\\*_~`|[\]<@]/g, "\\$&").replace(/^([ \t]*)([#>+-])/gm, "$1\\$2").replace(/^([ \t]*\d+)([.)])/gm, "$1\\$2")
    .replace(/^([ \t]*)=/gm, `$1${JOINER}=`).replace(/!$/, "\\!").replace(/w(?=ww\.)/gi, `$&${JOINER}`)
  // Whatever no URL has as it is could end a link early, and the rest of a webhook's text would be out of it. So could a
  // * or ~~ that closes the style around the link.
  const percent = (c) => `%${c.charCodeAt(0).toString(16).toUpperCase().padStart(2, "0")}`
  const encoded = (url) => url.replace(/[^\w.~:/?#[\]@!$&'()+,;=%\u0080-\uffff-]|~(?=~)/g, percent)
  // An address or a link in the label of a link could be a link of its own, and end the first one early.
  const labelled = (string) => string.replace(/:(?=\/\/)|@|\](?=\()/g, `$&${JOINER}`)

  // Discord pings only whom allowed_mentions names, so it names the people that the flow mentions and no one else.
  // <> around a URL keeps Discord from unfolding the page under the message. Its limit is 2,000 characters, and it does not
  // say how it counts an emoji. Here one is two or more, which can only cut a message too early.
  // https://docs.discord.com/developers/resources/webhook#execute-webhook
  const DISCORD = {
    text: ({ text: string }) => discordText(string),
    link: ({ href, text: label }) => (label === href ? `<${encoded(href)}>` : `[${discordText(labelled(label))}](<${encoded(href).replace(/[()]/g, percent)}>)`),
    date: ({ at }) => `<t:${at}:f>`,
    mention: ({ id }) => `<@${id}>`,
    code: (string) => (/[`\n]/.test(string) ? null : `\`${string}\``),
    bold: [ "**" ], italic: [ "*" ], strike: [ "~~" ]
  }
  const discord = messenger({
    title: "Discord", helper: "discord", localTime: true, mentions: "Discord user ID", most: 2000,
    body(pieces) {
      // Four spaces or a tab at the start of a line are code too, so those are spaces of another kind.
      const content = RichText.write(pieces, DISCORD).replace(/(^|\n)( *\t[ \t]*| {4,})/g, (match, start, space) => start + "\u00a0".repeat(space.length))
      const users = [ ...new Set(pieces.filter((piece) => piece.t === "mention").map((piece) => piece.id)) ].slice(0, 100)
      return { payload: { content, allowed_mentions: users.length ? { users } : { parse: [] } }, size: content.length }
    }
  })

  // Mail is plain text, so nothing in it is ever markup.
  const SUBJECT = 200 // characters
  const mail = messenger({
    title: "Mail", helper: "mail", frame: "mail", most: MOST,
    words: { ...wordsOf("Mail"), gets: "the mail that goes out", becomes: "postie would send this mail.", send: "Send a mail, which ends the run.", part: "mail", returns: '{ subject: "…", text: "…" }' },
    heading: { name: "subject", label: "Subject", hint: "Without a subject, the first line of the text is the subject." },
    body(pieces, typed) {
      const string = RichText.plain(pieces), subject = [ ...(typed || string.trim().split("\n", 1)[0].replace(/\s+/g, " ")) ]
      return { payload: { subject: subject.length > SUBJECT ? `${subject.slice(0, SUBJECT - 1).join("")}…` : subject.join(""), text: string }, size: string.length }
    }
  })

  // ---------- any endpoint ----------

  // Any URL that takes a request. A connection forwards the body of the event, until its flow says
  // otherwise. A text goes as it is, and anything else as JSON. Only JavaScript sets the fields with `code`. What is checked
  // here is checked again where the request is made, in the Ruby class.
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
    bundle: { cannot: "No bundles here: the endpoint reads one event from each request. “Most requests a second” in the destination slows a burst down." },

    finalize(output) {
      const more = Object.keys(output).filter((name) => !http.fields.some((f) => f.name === name))
      if (more.length) return { error: `An endpoint takes a body, a method, a path and headers. Remove ${more.join(", ")}.` }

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

  const destinations = { slack, discord, mail, http }
  for (const [ name, d ] of Object.entries(destinations)) {
    d.name = name // Users keeps the names by it that the kind mentions people with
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

  // ---------- bursts ----------

  // A burst of events as one message: a title, and a line for each of the first events, as many as fit. In the `bundle`
  // of a kind, `message` makes the payload of its pieces, with the size that counts against `most`.
  //
  // It mentions everyone whom its events mention, also where a line has no room for that, since nothing else would
  // tell them. Those of the events that are not listed stand at the end, up to a number that fits every kind.
  const LISTED = 10, LINE = 300, NAMED = 20

  // What `deliver` sends, as one line of a bundle: its first line that says something, and whom the rest mentions.
  function line(name, { payload, shown }) {
    const pieces = shown || destinations[name].read(payload.text)
    const first = RichText.trim(RichText.lines(pieces).find((one) => RichText.visible(one).trim() !== "") || [])
    const short = RichText.plain(first).length > LINE ? RichText.shorten(first, LINE) : first
    return [ ...short, ...RichText.mentioned(pieces, short) ]
  }

  function took(seconds) {
    const minutes = Math.max(1, Math.round(seconds / 60))
    if (minutes < 120) return `${minutes} min`
    return minutes < 48 * 60 ? `${Math.round(minutes / 60)} h` : `${Math.round(minutes / 1440)} d`
  }

  // The one message for these lines, oldest first: its payload, and its pieces for the preview.
  function bundle(name, all, { source, seconds }) {
    const { heading, bundle: { most, message } } = destinations[name]
    const title = `${all.length} events from ${RichText.cut(clean(source).replace(/\s+/g, " "), 100)} in ${took(seconds)}`
    for (let count = Math.min(all.length, LISTED); ; count--) {
      const listed = all.slice(0, count), rest = all.slice(count)
      const rows = [
        ...(heading ? [] : [ [ say(`${title}:`) ] ]),
        ...listed.map((one) => [ say("• "), ...one ]),
        ...(rest.length ? [ [ say(andMore(rest.length)), ...RichText.mentioned(rest.flat(), listed.flat()).slice(0, 2 * NAMED) ] ] : [])
      ]
      const { payload, shown, size } = message(rows.flatMap((row, k) => (k ? [ say("\n"), ...row ] : row)), heading && title)
      if (size <= most || count === 0) return { payload, shown }
    }
  }

  // ---------- running ----------

  // Finds the id that a destination mentions a person by, from a value that names them: an address, or a handle in
  // Users. `people` has their names by kind. A handle is one person's only within its kind, so where the source says
  // of which kind its values are, no other counts, and where two people fit, neither is mentioned. A deactivated person
  // still has their names, and nobody mentions them. Why a value stays plain text is said in `missing`.
  function finder(people, d, missing, { people: own } = {}) {
    const bare = (name) => name.replace(/^@/, "").toLowerCase()
    const called = (kind) => (kind === "email" ? "address" : kind === sources.github.people.kind ? sources.github.people.called : destinations[kind].mentions)
    let known = null // who has a name, and as what
    return (name) => {
      if (!name) return null
      if (!known) {
        known = new Map()
        for (const person of people) {
          const { deactivated, ...names } = person
          for (const kind of Object.keys(names)) {
            const key = bare(names[kind])
            if (!own || kind === own.kind || kind === "email") known.set(key, [ ...(known.get(key) || []), { person, kind } ])
          }
        }
      }
      const found = known.get(bare(name)) || [], { person } = found[0] || {}, shown = name.length > 60 ? `${name.slice(0, 59)}…` : name
      const doubtful = found.some((one) => one.person !== person)
      if (d.mentions && person && !doubtful && !person.deactivated && person[d.name]) return person[d.name]
      missing.add(!d.mentions ? `${d.title} has no mentions here, so ${shown} stays plain text.`
        : doubtful ? `${shown} is ${found.map((one) => `the ${called(one.kind)} of ${one.person.email}`).join(" and ")}, so it stays plain text.`
        : person && person.deactivated ? `${shown} is deactivated in Users, so it stays plain text.`
        : person ? `${shown} has no ${d.mentions} in Users, so it stays plain text.`
        : `Nobody in Users has the ${own ? own.called : "handle"} ${shown}, so it stays plain text.`)
      return null
    }
  }

  // `input` is the event whose values go through the helpers, if any do.
  function edge(name, nonce, people = [], input = null) {
    const d = destinations[name], missing = new Set()
    const find = finder(people, d, missing, input ? sourceOf(input) : undefined)
    return { name, title: d.title, fields: d.fields, fns: d.fns, tokens: d.tokens, helpers: d.helpers(nonce, find), helper: d.helper, literal: d.literal, returns: d.words.returns, missing }
  }

  // PostieCode (code.js) is only on the server.
  const isCode = (transform) => transform != null && transform.mode === "javascript"

  function validate(name, transform) {
    const e = edge(name, "")
    return coreValidate(transform, e) || (isCode(transform) ? root.PostieCode.fault(transform, e) : null)
  }

  // One event through a transform to the payload the destination would post. `shown` is its text in pieces, for
  // a preview, `cut` says that its end is missing, and `missing` is why a mention stays plain text.
  function deliver(name, transform, input, nonce, { people, ...options } = {}) {
    const e = edge(name, nonce, people, input)
    const result = isCode(transform) ? root.PostieCode.run(transform, input, e, options) : run(transform, input, e, options)
    if (result.status !== "send") return result
    const done = destinations[name].finalize(result.output, nonce)
    if (done.error) return Object.assign({}, result, { status: "error", message: done.error, step: result.trace && result.trace.stop.step })
    return Object.assign({}, result, { payload: done.payload, shown: done.shown, cut: done.cut, missing: [ ...e.missing ].slice(0, 5) })
  }

  root.PostieEdges = { sources, sourceOf, destinations, starter, edge, validate, deliver, line, bundle, shortPath }
})(globalThis)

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

  const { text, andMore, seconds, segments, read, run, validate: coreValidate } = root.PostieCore
  const RichText = root.PostieRichText, { MOST, say, utc } = RichText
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
      people: { kind: "github", called: "GitHub login" },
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
    watched: {
      title: "Watched URL",
      match: ({ headers, body }) => Object.keys(headers).length === 0 && typeof at(body, "title") === "string" && body.title.trim() !== "",
      describe: ({ body }) => named([ body.title ]),
      hints: {
        starter: { format: "{title} {link}", values: { title: pill("body.title"), link: pill("body.link") } },
        cases: []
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
  const limitOf = ({ title, most, unit = "characters" }) => `${title} takes at most ${grouped(most)} ${unit}`

  const tooLong = (limit) => ({ error: `The message is too long. ${limitOf(limit)}, and First characters shortens a long value.` })

  // What goes out of a chat message whose `size` is over the limit: its start, and in `cut` why. Or an error, where a title
  // or whom it mentions leave no room for that. `message` makes the payload of pieces, with the size that counts.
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
    tag: "App",
    mentions: "Slack member ID", // what Users calls the id that it mentions people by
    threads: { cannot: "Slack does not tell a webhook which message it posted, so a follow-up has nothing to reply to." },
    fields: [ TEXT ],
    fns: formats("Slack", { localTime: true, mentions: true }),
    tokens: {
      here: { label: "@here", hint: "Notifies everyone active in the channel", run: (ctx) => ctx.helpers.mention("here"), js: 'slack.mention("here")' },
      channel: { label: "@channel", hint: "Notifies everyone in the channel", run: (ctx) => ctx.helpers.mention("channel"), js: 'slack.mention("channel")' }
    },
    helpers: slackHelpers,

    // Slack itself cuts a text after 40,000 characters, wherever that is. It makes several messages of one with more than
    // about 4,000, and a bundle stays one. https://docs.slack.dev/reference/methods/chat.postMessage#truncating
    most: 40_000,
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
      const size = whole ? out.length : Infinity
      return size > slack.most ? shortened(slack.read(out), slack.bundle.message, slack, size) : { payload: { text: out } }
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

  // ---------- the other kinds of chat, and mail ----------

  // A kind whose `body` makes the payload of the pieces of its text (rich_text.js), and says the size that counts
  // against `most`. The other fields are one line each: `extra` over the text, where typed styles say nothing, and
  // `after` under it.
  function messenger({ title, helper, body, most, unit, frame = "chat", localTime = false, mentions, extra = [], main = TEXT, after = [], ...kind }) {
    const fields = [ ...extra, main, ...after ]
    const message = (pieces, heads, lines = []) => ({ shown: heads[0] ? [ { t: "text", text: `${heads[0]}\n`, bold: true }, ...pieces ] : pieces, ...body(pieces, ...heads, ...lines) })
    return {
      title, helper, fields, mentions, words: wordsOf(title), frame, tokens: {},
      calls: [ "text(value)", "link(url, label)", ...(mentions ? [ "person(login)" ] : []), "date(value)" ].map((call) => `${helper}.${call}`),
      fns: formats(title, { localTime, mentions: Boolean(mentions) }),
      literal: true,
      helpers: RichText.helpers,
      read: (markup) => [ JSON.parse(markup) ],
      finalize(output, nonce) {
        const more = Object.keys(output).filter((name) => !fields.some((field) => field.name === name))
        if (more.length) return { error: `${title} takes ${listed(fields.map((field) => field.name))}. Remove ${more.join(", ")}.` }
        const { pieces, whole } = RichText.parse(output[main.name], nonce, most)
        if (RichText.visible(pieces).trim() === "") return { error: `${title} needs ${main.name === "text" ? "text" : `a ${main.name}`}, and the ${main.name} is empty.` }
        const heads = extra.map((field) => RichText.visible(RichText.parse(output[field.name], nonce).pieces).replace(/\s+/g, " ").trim())
        const lines = after.map(({ name, list }) => (list ? listOf : RichText.line)(output[name], nonce))
        const done = whole ? message(pieces, heads, lines) : { size: Infinity }, limit = { title, most, unit }
        if (done.error || done.size <= most) return done
        return frame === "chat" ? shortened(pieces, (some) => message(some, heads), limit, done.size) : tooLong(limit)
      },
      bundle: { most, message },
      ...kind
    }
  }

  // The names that a text has with commas between them, or a list of JavaScript. A list of the event is in a text as JSON,
  // and an item of it can be an object with a name, as GitHub sends its labels.
  function listOf(value, nonce) {
    const named = (items) => [ items ].flat(Infinity).map((item) => text(item && item.name ? item.name : item)).join(",")
    const read = (string) => {
      try { return /^[[{]/.test(string) ? named(JSON.parse(string)) : string } catch (e) { return string }
    }
    return RichText.line(typeof value === "object" ? named(value) : value, nonce, read).split(",").map((name) => name.trim()).filter(Boolean)
  }

  const listed = (names) => (names.length > 2 ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]}` : names.join(" and "))

  // The first line of a text, for a kind that has a title where the flow has none.
  function headline(typed, string, most) {
    const first = [ ...(typed || string.trim().split("\n", 1)[0].replace(/\s+/g, " ")) ]
    return first.length > most ? `${first.slice(0, most - 1).join("")}…` : first.join("")
  }

  function bytes(string) {
    let n = 0
    for (const c of string) n += c < "\u0080" ? 1 : c < "\u0800" ? 2 : c.length === 1 ? 3 : 4
    return n
  }

  // Markdown with a backslash before every character that it could read. A line that starts like a heading, a
  // quote or a list starts with something else, and a link after a ! would be an image.
  const JOINER = "\u2060" // shows nothing, and keeps the characters around it from being read together
  const markdown = (string) => string.replace(/[\\*_~`|[\]]/g, "\\$&").replace(/^([ \t]*)([#>+-])/gm, "$1\\$2").replace(/^([ \t]*\d+)([.)])/gm, "$1\\$2")
    .replace(/^([ \t]*)=/gm, `$1${JOINER}=`).replace(/!$/, "\\!").replace(/w(?=ww\.)/gi, `$&${JOINER}`)
  // Whatever no URL has as it is could end a link early, and the rest of a webhook's text would be out of it. So could a
  // * or ~~ that closes the style around the link.
  const percent = (c) => `%${c.charCodeAt(0).toString(16).toUpperCase().padStart(2, "0")}`
  const encoded = (url) => url.replace(/[^\w.~:/?#[\]@!$&'()+,;=%\u0080-\uffff-]|~(?=~)/g, percent)
  // An address or a link in the label of a link could be a link of its own, and end the first one early.
  const labelled = (string) => string.replace(/:(?=\/\/)|@|\](?=\()/g, `$&${JOINER}`)
  const markdownSyntax = (escape, address = encoded) => ({
    text: ({ text: string }) => escape(string),
    link: ({ href, text: label }) => (label === href ? `<${address(href)}>` : `[${escape(labelled(label))}](${address(href).replace(/[()]/g, percent)})`),
    date: (piece) => piece.text,
    code: (string) => (/[`\n]/.test(string) ? null : `\`${string}\``),
    bold: [ "**" ], italic: [ "*" ], strike: [ "~~" ]
  })
  // Four spaces or a tab at the start of a line are code too, so those are spaces of another kind.
  const inMarkdown = (pieces, syntax) => RichText.write(pieces, syntax).replace(/(^|\n)( *\t[ \t]*| {4,})/g, (match, start, space) => start + "\u00a0".repeat(space.length))

  // Discord pings only whom allowed_mentions names, so it names the people that the flow mentions and no one else.
  // <> around a URL keeps Discord from unfolding the page under the message. Its limit is 2,000 characters, and it does not
  // say how it counts an emoji. Here one is two or more, which can only cut a message too early.
  // https://docs.discord.com/developers/resources/webhook#execute-webhook
  const discordText = (string) => markdown(string).replace(/[<@]/g, "\\$&")
  const DISCORD = {
    ...markdownSyntax(discordText),
    link: ({ href, text: label }) => (label === href ? `<${encoded(href)}>` : `[${discordText(labelled(label))}](<${encoded(href).replace(/[()]/g, percent)}>)`),
    date: ({ at }) => `<t:${at}:f>`,
    mention: ({ id }) => `<@${id}>`
  }
  const discord = messenger({
    title: "Discord", helper: "discord", tag: "App", localTime: true, mentions: "Discord user ID", most: 2000,
    threads: { cannot: "A Discord webhook can start a thread only in a forum channel, and never under a message in a text channel." },
    body(pieces) {
      const content = inMarkdown(pieces, DISCORD)
      const users = [ ...new Set(pieces.filter((piece) => piece.t === "mention").map((piece) => piece.id)) ].slice(0, 100)
      return { payload: { content, allowed_mentions: users.length ? { users } : { parse: [] } }, size: content.length }
    }
  })

  // A card of plain runs of text: a TextRun knows no Markdown, so nothing that a webhook writes is read as markup.
  // https://learn.microsoft.com/adaptive-cards/authoring-cards/text-features
  const teams = messenger({
    title: "Teams", helper: "teams", tag: "Workflow", most: 28 * 1024, unit: "bytes",
    threads: { cannot: "Teams takes a message without saying where it went, so a follow-up has nothing to reply to." },
    extra: [ { name: "title", label: "Title", heading: true, hint: "A title over the text, when it needs one." } ],
    body(pieces, title) {
      const run = (piece) => ({
        type: "TextRun", text: piece.text,
        ...(piece.bold && { weight: "Bolder" }), ...(piece.italic && { italic: true }), ...(piece.strike && { strikethrough: true }), ...(piece.code && { fontType: "Monospace" }),
        ...(piece.t === "link" && { selectAction: { type: "Action.OpenUrl", url: piece.href } })
      })
      // Each line is a block of its own, and an empty line is the space above the next one.
      const lines = RichText.lines(pieces).map((line) => line.map(run))
      const blocks = lines.map((inlines, k) => ({ type: "RichTextBlock", spacing: k && lines[k - 1].length ? "None" : "Medium", inlines })).filter(({ inlines }) => inlines.length)
      if (title) blocks.unshift({ type: "RichTextBlock", inlines: [ { type: "TextRun", text: title, weight: "Bolder", size: "Medium" } ] })
      const content = { $schema: "http://adaptivecards.io/schemas/adaptive-card.json", type: "AdaptiveCard", version: "1.4", msteams: { width: "Full" }, body: blocks }
      const payload = { type: "message", attachments: [ { contentType: "application/vnd.microsoft.card.adaptive", contentUrl: null, content } ] }
      return { payload, size: bytes(JSON.stringify(payload)) }
    }
  })

  // Google Chat reads Markdown when a message asks for it, and only Markdown can escape what it reads. The joiner
  // after < also keeps <users/all> a text in the older syntax, which webhooks have unless a message says otherwise.
  // https://developers.google.com/workspace/chat/format-messages
  const GOOGLE_CHAT = {
    ...markdownSyntax((string) => markdown(string).replace(/</g, `\\<${JOINER}`).replace(/&/g, "\\&")),
    mention: ({ id }) => `<chat-user data-user="users/${id}">`
  }
  const googleChat = messenger({
    title: "Google Chat", helper: "googleChat", tag: "App", mentions: "Google Chat user ID", most: 32_000, unit: "bytes",
    threads: { by: "Follow-ups go under the first message with the same value. Google Chat keeps the thread by a key that postie makes of it." },
    body(pieces) {
      // Two spaces before a new line keep it a new line.
      const string = inMarkdown(pieces, GOOGLE_CHAT).replace(/([^\n])\n(?=[^\n])/g, "$1  \n")
      return { payload: { text: string, markupSyntax: "MARKUP_SYNTAX_MARKDOWN" }, size: bytes(string) }
    }
  })

  const html = (string) => string.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;")

  // Telegram's HTML. It finds an @username in any text, so a joiner keeps the @ of a webhook apart from its word.
  // https://core.telegram.org/bots/api#html-style
  const telegramText = (string) => html(string).replace(/@(?=\w|$)/g, `@${JOINER}`)
  const TELEGRAM = {
    text: (piece) => telegramText(piece.text),
    link: ({ href, text: label }) => `<a href="${html(href)}">${telegramText(label)}</a>`,
    date: ({ at, text: fallback }) => `<tg-time unix="${at}" format="Dt">${fallback}</tg-time>`,
    mention: ({ id, text: name }) => `<a href="tg://user?id=${id}">${telegramText(name)}</a>`,
    code: (string) => `<code>${html(string)}</code>`,
    bold: [ "<b>", "</b>" ], italic: [ "<i>", "</i>" ], strike: [ "<s>", "</s>" ]
  }
  const telegram = messenger({
    title: "Telegram", helper: "telegram", tag: "Bot", localTime: true, mentions: "Telegram user ID", most: 4096,
    threads: { by: "Follow-ups reply to the first message with the same value, by the ID that Telegram gave back for it." },
    sends: "POST body. postie adds the chat ID",
    // The limit counts the text that a reader sees, not its HTML.
    body: (pieces) => ({ payload: { text: RichText.write(pieces, TELEGRAM), parse_mode: "HTML", link_preview_options: { is_disabled: true } }, size: RichText.visible(pieces).length })
  })

  // Matrix takes the same message twice, as plain text and as HTML. With m.mentions in it, clients ping only whom
  // that names, and no longer look for @room and names in the text.
  // https://spec.matrix.org/latest/client-server-api/#user-and-room-mentions
  const matrixText = (string) => html(string.replace(/@(?=room)/gi, `@${JOINER}`)).replace(/\n/g, "<br>")
  const MATRIX = {
    text: (piece) => matrixText(piece.text),
    link: ({ href, text: label }) => `<a href="${html(href)}">${matrixText(label)}</a>`,
    date: (piece) => piece.text,
    mention: ({ id, text: name }) => `<a href="https://matrix.to/#/${html(encodeURI(id))}">${html(name)}</a>`,
    code: (string) => `<code>${matrixText(string)}</code>`,
    bold: [ "<strong>", "</strong>" ], italic: [ "<em>", "</em>" ], strike: [ "<del>", "</del>" ]
  }
  const matrix = messenger({
    title: "Matrix", helper: "matrix", tag: "Bot", mentions: "Matrix user ID",
    most: 60_000, unit: "bytes", // of the 65,536 that an event takes with what the homeserver adds to it
    sends: "PUT body",
    threads: { by: "Follow-ups go in a thread under the first message with the same value, by the event ID that the homeserver gave back for it." },
    body(pieces) {
      const ids = [ ...new Set(pieces.filter((piece) => piece.t === "mention").map((piece) => piece.id)) ]
      const payload = {
        msgtype: "m.text", body: RichText.plain(pieces).replace(/@(?=room)/gi, `@${JOINER}`),
        format: "org.matrix.custom.html", formatted_body: RichText.write(pieces, MATRIX), "m.mentions": ids.length ? { user_ids: ids } : {}
      }
      return { payload, size: bytes(JSON.stringify(payload)) }
    }
  })

  // Mattermost finds @names, #tags and ~channels in any text, and in a URL that it does not take for a link. It also
  // reads <!channel> as Slack does, and makes a link of any <a|b>, even with a backslash before the |. A joiner keeps
  // each apart from its word, and no | goes out as it is. Its Markdown takes a backslash before a word as it is.
  // https://developers.mattermost.com/integrate/webhooks/incoming/
  const mattermostText = (string) => markdown(string).replace(/\\\\(?=\w)/g, "\\").replace(/(?:\\[~#]|[<@#&])(?=\S|$)/g, `$&${JOINER}`).replace(/\\\|/g, "&#124;")
  const mattermostSyntax = markdownSyntax(mattermostText, (url) => encoded(url).replace(/@/g, percent))
  const MATTERMOST = {
    ...mattermostSyntax,
    code: (string) => (string.includes("|") ? null : mattermostSyntax.code(string)),
    mention: ({ id }) => `${JOINER}@${id}${JOINER}` // else the text before or after it could make it another name
  }
  const mattermost = messenger({
    title: "Mattermost", helper: "mattermost", tag: "Bot", mentions: "Mattermost username", most: 16_383,
    threads: { cannot: "Mattermost answers a webhook only with ok, so postie never learns which message a follow-up would reply to." },
    body(pieces) {
      const string = inMarkdown(pieces, MATTERMOST)
      return { payload: { text: string }, size: string.length }
    }
  })

  // Mail is plain text, so nothing in it is ever markup.
  const mail = messenger({
    title: "Mail", helper: "mail", frame: "mail", most: MOST,
    words: { ...wordsOf("Mail"), gets: "the mail that goes out", becomes: "postie would send this mail.", send: "Send a mail, which ends the run.", part: "mail", returns: '{ subject: "…", text: "…" }' },
    threads: { by: "Follow-ups answer the first mail with the same value and keep its subject, which is how mail programs find a thread." },
    extra: [ { name: "subject", label: "Subject", heading: true, hint: "Without a subject, the first line of the text is the subject." } ],
    body(pieces, subject) {
      const string = RichText.plain(pieces)
      return { payload: { subject: headline(subject, string, 200), text: string }, size: string.length }
    }
  })

  // ---------- issue trackers ----------

  // One issue for each value of `key`. Later events with the same value comment on it, or close it.
  function tracker({ title, labels, write, ...kind }) {
    const words = {
      ...wordsOf(title), gets: `the issue ${title} would get`, becomes: "This event goes to the issue below.", send: "Open an issue or comment on one, which ends the run.",
      part: "issue", preview: "Issue", returns: `{ title: "…", body: "…", ${labels ? 'labels: ["…"], ' : ""}key: "…", state: "open" }`
    }
    return messenger({
      title, words, frame: "record", most: MOST, main: { name: "body", label: "Body", required: true },
      bundle: { cannot: "No bundles here: each event opens an issue or comments on one. Events with the same value in “Same issue for” share one." },
      threads: { cannot: "An issue has no thread. Instead, events with the same value in “Same issue for”, or in key of the JavaScript, comment on one issue." },
      extra: [ { name: "title", label: "Title", heading: true, hint: "Without a title, the first line of the body is the title." } ],
      after: [
        ...(labels ? [ { name: "labels", label: "Labels", list: true, hint: "With commas, or as a list. Only a new issue gets them." } ] : []),
        { name: "key", label: "Same issue for", hint: "A value that events share, such as an order number." },
        { name: "state", label: "State", hint: "closed closes the issue, without a comment." }
      ],
      body(pieces, typed, ...lines) {
        const [ names, key, state ] = labels ? lines : [ [], ...lines ], string = write(pieces)
        if (![ "", "open", "closed" ].includes(state.toLowerCase())) return { error: `The state of an issue is open or closed, and not ${state.slice(0, 60)}.` }
        const payload = { title: headline(typed, RichText.visible(pieces), 256), body: string, state: state.toLowerCase() || "open" }
        if (names.length > 100) return { error: `${title} takes at most 100 labels.` }
        if (names.length) payload.labels = names
        if (key) payload.key = key.slice(0, 1000)
        return { payload, size: string.length, thread: payload.key || "", shown: pieces }
      },
      ...kind
    })
  }

  // GitHub notifies every @name, and leaves a note on every issue that it finds: by its number, also after a backslash, by
  // a path such as acme/billing/issues/5, and by its URL, also under a label. So a joiner keeps the @ and the number of a
  // webhook apart from what is next to them, also after a mention, and a URL goes to the address that GitHub has for a
  // link without a note. Two $ make a formula, which can hold a link of its own, and only a tag around each keeps them
  // apart. A backslash before < and & leaves no HTML of a webhook, so none can write the comment that postie knows its own
  // issues by. A bare URL would take the backslash along, so a joiner keeps GitHub from reading ftp:// as one. Nothing of
  // this holds in a title: GitHub tells of mentions in a body and of references in a conversation, and a title makes
  // neither.
  // https://docs.github.com/get-started/writing-on-github/working-with-advanced-formatting/autolinked-references-and-urls
  // https://docs.github.com/get-started/writing-on-github/working-with-advanced-formatting/writing-mathematical-expressions
  // https://docs.github.com/en/rest/using-the-rest-api/issue-event-types#mentioned
  const githubText = (string) => markdown(string).replace(/[<&]/g, "\\$&").replace(/ftp:(?=\/\/)/gi, `$&${JOINER}`).replace(/(^|\W)@(?=\w|$)/g, `$1@${JOINER}`)
    .replace(/(?:#|\bGH-|\/(?:issues|pull|discussions)\/)(?=\d|$)/gi, `$&${JOINER}`)
  // Both trackers also read &#49; in a URL as a 1.
  const addressed = (url) => encoded(url).replace(/&(?=#?\w+;)/g, "&amp;")
  const withoutNote = (url) => url.replace(/^https?:\/\/(?:www\.)?github\.com(?=(?:\/[^/]+){2}\/(?:issues|pull|discussions)\/\d)/i, "https://redirect.github.com")
  const githubSyntax = (escape) => {
    const syntax = markdownSyntax(escape, addressed)
    return { ...syntax, mention: ({ id }) => `@${id}${JOINER}`, link: ({ href, text: label }) => syntax.link({ href: withoutNote(href), text: label === href ? withoutNote(href) : label }) }
  }
  const GITHUB = githubSyntax(githubText), GITHUB_WITH_DOLLARS = githubSyntax((string) => githubText(string).replace(/\$/g, "<span>$$</span>"))
  const githubIssues = tracker({
    title: "GitHub Issues", helper: "github", mentions: "GitHub login", handle: "github", labels: true,
    write: (pieces) => inMarkdown(pieces, RichText.visible(pieces).split("$").length > 2 ? GITHUB_WITH_DOLLARS : GITHUB)
  })

  // Linear makes a mention of every URL of its own: it notifies the person whose page that is, and relates the issue to
  // the one that it leads to. So such a URL of a webhook stays a text, and so does one whose host could be Linear's in
  // another writing. https://linear.app/developers/graphql#adding-mentions-in-markdown https://linear.app/docs/editor
  const LINEARS = /^https?:\/\/(?:(?:[^/?#]*[.@])?linear\.app\.?(?![\w.-])|[^/?#]*[%\u0080-\uffff])/i
  const linearText = markdownSyntax((string) => markdown(string).replace(/[<&]/g, "\\$&").replace(/https?:(?=\/\/)|\blinear\.(?=app(?![\w-]|\.\w))/gi, `$&${JOINER}`), addressed)
  const LINEAR = {
    ...linearText,
    link: (piece) => (LINEARS.test(piece.href) ? linearText.text({ text: piece.text === piece.href ? piece.href : `${piece.text} ${piece.href}` }) : linearText.link(piece))
  }
  const linear = tracker({
    title: "Linear", helper: "linear",
    // Two spaces before a new line keep it a new line.
    write: (pieces) => inMarkdown(pieces, LINEAR).replace(/([^\n])\n(?=[^\n])/g, "$1  \n")
  })

  // ---------- a queue, a bucket and any endpoint ----------

  // A text goes as it is, and as JSON when it reads as JSON. Anything else is written as JSON.
  const empty = (body) => body == null || (typeof body === "string" && body.trim() === "")

  // A kind that takes the event itself, and one line of text beside it. What is checked here is checked again where
  // the request is made, in the Ruby class.
  function store({ title, beside, check, words, ...kind }) {
    const fields = [ { name: "body", label: "Body", required: true, hint: "The text of it, or a field such as body for the whole event." }, beside ]
    return {
      title, fields, words: { ...words, returns: `{ body, ${beside.name} }` }, calls: [], frame: "record", fns: {}, tokens: {}, helpers: () => ({}),
      starter: { format: "{body}", values: { body: pill("body") } },
      finalize(output) {
        const more = Object.keys(output).filter((name) => !fields.some((field) => field.name === name))
        if (more.length) return { error: `${title} takes a body and a ${beside.name}. Remove ${more.join(", ")}.` }
        if (empty(output.body)) return { error: "The body is empty." }
        const line = text(output[beside.name]).trim(), error = line && check(line)
        return error ? { error } : { payload: { body: output.body, ...(line && { [beside.name]: line }) } }
      },
      ...kind
    }
  }

  const sqs = store({
    title: "SQS queue",
    words: { gets: "the message the queue would get", becomes: "This event becomes the queue message below.", send: "Put a message in the queue, which ends the run.", part: "body", preview: "Queue message" },
    threads: { cannot: "A queue has no threads. Messages of one group reach the consumer of a FIFO queue in order." },
    bundle: { cannot: "No bundles here: your consumer reads one event from each message." },
    beside: { name: "group", label: "Group", hint: "A value such as a customer ID. A FIFO queue keeps the order within one group." },
    check: (group) => !/^[!-~]{1,128}$/.test(group) && "A group is at most 128 letters, digits and marks, without spaces."
  })

  const s3 = store({
    title: "S3 bucket",
    words: { gets: "the object the bucket would get", becomes: "This event becomes the object below.", send: "Store an object, which ends the run.", part: "body", preview: "Object" },
    threads: { cannot: "A bucket has no threads. Each event is an object of its own, under its own key." },
    bundle: { cannot: "No bundles here: each event is an object of its own." },
    beside: { name: "key", label: "Key", hint: "Without a key, postie makes one of the source, the day and the event." },
    check: (key) => (key.endsWith("/") ? "The key ends with /, so the name of the object is missing." : key.split("/").some((part) => part === "." || part === "..") && "A key has no . or .. between its slashes, and no control characters.")
  })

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
    bundle: { cannot: "No bundles here: the endpoint reads one event from each request. “Most requests a second” in the destination slows a burst down." },

    finalize(output) {
      const more = Object.keys(output).filter((name) => !http.fields.some((f) => f.name === name))
      if (more.length) return { error: `An endpoint takes a body, a method, a path and headers. Remove ${more.join(", ")}.` }

      const { body } = output
      if (empty(body)) return { error: "The body is empty." }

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

  const destinations = { slack, discord, teams, google_chat: googleChat, telegram, matrix, mattermost, mail, github_issues: githubIssues, linear, sqs, s3, http }
  for (const [ name, d ] of Object.entries(destinations)) {
    d.name = name
    d.sends = d.sends || "POST body"
    d.handle = d.handle || name // what Users keeps the names by that it mentions people with
    d.main = d.fields.find((f) => f.required).name
    d.heading = (d.fields.find((f) => f.heading) || {}).name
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
      const { payload, shown, size } = message(rows.flatMap((row, k) => (k ? [ say("\n"), ...row ] : row)), heading ? [ title ] : [])
      if (size <= most || count === 0) return { payload, shown }
    }
  }

  // ---------- running ----------

  // Finds the id that a destination mentions a person by, from a value that names them: an address, or a handle in
  // Users. `people` has their names by kind. A handle is one person's only within its kind, so where the source says
  // of which kind its values are, no other counts, and where two people fit, neither is mentioned. A deactivated person
  // still has their names, and nobody mentions them. Why a value stays plain text is said in `missing`. GitHub has no
  // IDs of its own here, and a name that a person has elsewhere can be someone else's login there, so for GitHub every
  // value is a login.
  function finder(people, d, missing, { people: own = d.handle === "github" ? sources.github.people : undefined } = {}) {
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
      if (d.mentions && person && !doubtful && !person.deactivated && person[d.handle]) return person[d.handle]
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
  // a preview, `cut` says that its end is missing, `missing` is why a mention stays plain text, and `thread` is the value
  // that keeps one thread.
  function deliver(name, transform, input, nonce, { people, ...options } = {}) {
    const e = edge(name, nonce, people, input)
    const result = isCode(transform) ? root.PostieCode.run(transform, input, e, options) : run(transform, input, e, options)
    if (result.status !== "send") return result
    const done = destinations[name].finalize(result.output, nonce)
    if (done.error) return Object.assign({}, result, { status: "error", message: done.error, step: result.trace && result.trace.stop.step })
    const thread = done.thread !== undefined ? done.thread : transform.thread === undefined ? "" : text(read(input, transform.thread)).slice(0, 1000)
    return Object.assign({}, result, { payload: done.payload, shown: done.shown, cut: done.cut, missing: [ ...e.missing ].slice(0, 5), thread })
  }

  root.PostieEdges = { sources, sourceOf, destinations, starter, edge, validate, deliver, line, bundle, shortPath }
})(globalThis)

// The Transform pane: the flow as a column of steps, each step with what it does to the selected event
// and, where the run of that event ended, how. On webhook, then Filter ("Only continue if"), Route with
// its cases and "Everything else", and Send.
import "transform/core"
import { h, icon, badge, mark, fault, warning, tag, tabs, button, iconButton, textField, selectField, menuHead, menuRow, keepFocus } from "editor/dom"
import { normText, nextId, isEnd, kindOf, isDate, norm, shortPath, show, listed, valuesIn, fieldsOf, readableKey, startsWord } from "editor/model"
import { passing, taking } from "editor/kinds"

const { PostieCore: Core } = globalThis
const ROOTS = [ "body", "headers", "event", "source" ]
const FN_SHORT = { first: (f) => `first ${f.n}`, line: () => "first line", after: () => "text after", before: () => "text before", replace: () => "replace", upper: () => "upper", lower: () => "lower", count: () => "count", fallback: () => "if empty", date: () => "date" }
const SEPARATORS = [ [ "\n", "new line" ], [ ", ", "comma" ], [ " ", "space" ], [ "", "nothing" ] ]
const MANY = 100 // values, to find one and to offer them
const STYLES = [ [ "datetime", "Date and time in UTC" ], [ "date", "Date only" ], [ "relative", "Relative to when postie got it" ] ]

export class FlowPane {
  constructor(editor, element) {
    this.editor = editor
    this.element = element
    this.lastCaret = null
    this.onSelection = () => {
      const selection = getSelection()
      const node = selection.rangeCount && selection.anchorNode
      const host = node && (node.nodeType === Node.TEXT_NODE ? node.parentElement : node)
      const gap = host && host.closest && host.closest(".flow-gap")
      if (gap && this.element.contains(gap)) this.lastCaret = { row: gap.parentElement.dataset.row, i: Number(gap.dataset.i), offset: caretOffset(gap) }
    }
    document.addEventListener("selectionchange", this.onSelection)
    this.listen()
  }

  destroy() {
    document.removeEventListener("selectionchange", this.onSelection)
  }

  get state() { return this.editor.state }
  get flow() { return this.editor.state.flow }
  get edge() { return this.editor.edge }
  get destination() { return this.editor.destination }

  // ---------- the whole pane ----------

  render() {
    const caret = this.caretNow()
    // The region of the flow has the focus too, for a person who scrolls it with the keyboard.
    keepFocus(() => this.element.querySelectorAll("button, select, [role=region]"), () => this.draw(), { preventScroll: true })
    if (caret) this.focusGap(caret.row, caret.i, caret.offset, { preventScroll: true })
  }

  draw() {
    const { state } = this
    this.reg = { pills: [], rules: [], steps: {}, ends: {}, branches: [], kinds: [], eachCounts: [], samples: [] }
    this.body = h("div", { class: "editor-scroll flow", tabindex: "0", role: "region", "aria-label": "Flow", "aria-busy": String(state.loading) },
      h("div", { class: "surface flow-node flow-webhook" },
        h("div", { class: "flow-head" },
          h("span", { class: "flow-icon" }, icon("sources")),
          h("h3", { text: "On webhook" }),
          h("span", { class: "note", text: `${state.sourceName} · every event starts here` })),
        this.end("webhook")),
      ...this.steps(this.flow.steps, null),
      this.editor.history.element)
    this.element.replaceChildren(
      h("header", { class: "editor-pane-header" },
        h("h2", { class: "editor-pane-title", text: "Transform" }),
        this.editor.meter,
        h("span", { class: "actions editor-pane-tools" },
          h("span", { class: "note", id: "pills-show", text: "Pills show" }),
          tabs({ "aria-labelledby": "pills-show" }, [ [ "values", "Values" ], [ "paths", "Fields" ] ], state.pills, (pills) => { state.pills = pills; this.editor.hold(() => this.render()) }))),
      this.body)
    this.paint()
    this.editor.popover.follow(this.element)
  }

  // What a person adds can end up below the edge of the pane. An open menu stays at its opener instead.
  reveal(element) {
    if (!this.editor.popover.isOpen) element.scrollIntoView({ block: "nearest" })
  }

  // The nodes of one list of steps, with a + wherever a step can go in.
  steps(list, owner) {
    const out = list.flatMap((step, i) => [ this.between(list, i, owner, step.id), this.node(step, list, owner && !list.some(isEnd) && step === list.at(-1)) ])
    if (!list.some(isEnd)) out.push(this.between(list, list.length, owner, `end:${ownerKey(owner)}`))
    return out
  }

  between(list, index, owner, next) {
    return h("div", { class: "flow-between", "data-next": next },
      iconButton("plus", "Add a step here", { variant: "secondary", class: "flow-add", onclick: (e) => this.openAddMenu(e.currentTarget, list, index, owner) }))
  }

  // The last line of a step, for how the run of the event ended there. A branch without a Send says so where it ends.
  end(key, skips = false) {
    const element = h("div", { class: "flow-end" })
    this.reg.ends[key] = { element, skips }
    return element
  }

  node(step, list, skips) {
    const remove = (extra) => iconButton("close", "Delete this step", { class: extra, onclick: () => this.deleteStep(step, list) })
    let element
    if (step.type === "filter") {
      const kinds = (extra) => this.kindsNote(passing, (trace) => trace.steps[step.id]?.passed, extra)
      element = h("div", { class: "surface flow-node flow-filter", "data-step": step.id, "data-drop": "rules" },
        h("div", { class: "flow-head" },
          h("span", { class: "flow-icon" }, icon("filter")),
          h("h3", { text: "Only continue if" }),
          this.matchSelect(step), kinds("flow-beside"), this.headTools(this.addRuleButton(step, "flow-beside"), remove())),
        step.rules.length ? this.rules(step) : h("p", { class: "note", text: "No rules yet, so every event continues. Add a rule, or drop a field from Input here." }),
        this.more(step, kinds()),
        this.end(step.id, skips))
      element.rulesOwner = step
    } else if (step.type === "send") {
      const sample = h("span", { class: "label" })
      this.reg.samples.push({ element: sample, step: step.id })
      const title = [ h("span", { class: "flow-icon" }, icon("destinations")), h("span", { class: "flow-send-label" }, h("h3", { text: `Send to ${this.destination.title}` }), sample) ]
      const { fields } = this.destination
      element = h("div", { class: "surface flow-node flow-send", "data-step": step.id },
        fields.length === 1 ? h("div", { class: "flow-send-row" }, title, remove("flow-stacked"), this.sendField(step, fields[0], this.destination.words.part, remove("flow-beside")))
          : [ h("div", { class: "flow-head" }, title, this.headTools(remove())), ...fields.map((field) => h("div", { class: "flow-send-row" }, h("span", { class: "flow-field-label", text: field.label }), this.sendField(step, field, field.label.toLowerCase()))) ],
        this.end(step.id))
    } else {
      element = h("div", { class: "surface flow-node flow-route", "data-step": step.id, "data-drop": "case" },
        h("div", { class: "flow-head" },
          h("span", { class: "flow-icon" }, icon("route")),
          h("h3", { text: "Route" }),
          h("span", { class: "note", text: "the first case that matches runs" }),
          this.headTools(button("+ Case", { "data-menu": menuKey(step), onclick: (e) => this.openCaseMenu(e.currentTarget, step) }), remove())),
        this.end(step.id))
      element.route = step
      this.reg.steps[step.id] = element
      return h("div", { class: "flow-route-wrap" }, element,
        h("div", { class: "flow-cases" }, step.cases.map((c, k) => this.caseBranch(step, c, k)), this.otherwiseBranch(step)))
    }
    this.reg.steps[step.id] = element
    return element
  }

  // One text of a Send with its tools.
  sendField(step, { name, hint, label }, part, ...tools) {
    const key = `${step.id}.${name}`
    return h("div", { class: "flow-send-field" },
      this.textRow(step.fields[name], { key, step: step.id, scope: (e) => e, path: "", hint, label }),
      h("span", { class: "actions flow-tools" },
        iconButton("plus", `Add a field to the ${part}`, { onmousedown: (e) => e.preventDefault(), onclick: (e) => this.openFieldPicker(e.currentTarget, { title: `Add a field to the ${part}`, step: step.id, pick: (path) => this.insertAt(key, valuePart(path), this.lastGapIn(key)) }) }),
        name === this.destination.main && this.destination.ids && this.mentionButton(step), ...tools))
  }

  // The kinds of event that pass a filter or take a case, where `holds` says so for the trace of an event.
  kindsNote(says, holds, extra = "") {
    const element = h("span", { class: `note flow-kinds ${extra}`.trim() })
    this.reg.kinds.push({ element, says, holds })
    return element
  }

  matchSelect(owner) {
    if (owner.rules.length < 2) return null
    return selectField({ "aria-label": "Match", onchange: (e) => { owner.match = e.target.value; this.editor.changed() } },
      [ [ "all", "all of" ], [ "any", "any of" ] ].map(([ value, label ]) => h("option", { value, selected: owner.match === value, text: label })))
  }

  // The buttons at the end of a header wrap together, so a narrow pane keeps them in one row.
  headTools(...children) {
    return h("span", { class: "actions flow-tools flow-head-tools" }, children)
  }

  // Where the rules wrap, what adds one goes after the last of them, and so does what they let through.
  more(owner, kinds) {
    return h("div", { class: "flow-more flow-stacked" }, this.addRuleButton(owner), kinds)
  }

  addRuleButton(owner, extra) {
    return button("+ Rule", { class: extra, "data-add-rule": true, title: "Add a rule. You can also drop a field from Input here.", onclick: (e) => this.openFieldPicker(e.currentTarget, { title: "Add a rule on…", pick: (path) => this.addRule(owner, path) }) })
  }

  focusRuleButton(step) {
    [ ...step.querySelectorAll("[data-add-rule]") ].find((button) => button.checkVisibility()).focus()
  }

  caseBranch(route, c, k) {
    const kinds = (extra) => this.kindsNote(taking, (trace) => Object.values(trace.cases).includes(c.id), extra)
    const remove = iconButton("close", "Delete this case", { onclick: () => { route.cases.splice(route.cases.indexOf(c), 1); this.editor.changed({ rerender: true }) } })
    const label = textField({ class: "flow-case-name", value: c.label || "", placeholder: `Case ${k + 1}`, "aria-label": "Case name",
      oninput: (e) => { c.label = e.target.value; this.editor.changed() } })
    const box = h("div", { class: "surface flow-node flow-case", "data-step": c.id, "data-drop": "rules" },
      h("div", { class: "flow-head" }, tag(k ? "Else if" : "If"), label, this.matchSelect(c), kinds("flow-beside"), this.headTools(this.addRuleButton(c, "flow-beside"), remove)),
      c.rules.length ? this.rules(c) : h("p", { class: "note", text: "No rules yet, so this case takes no event. Add a rule, or drop a field from Input here." }),
      this.more(c, kinds()),
      this.end(c.id, !c.steps.length))
    box.rulesOwner = c
    const element = h("div", { class: "flow-branch", "data-branch": c.id }, box, h("div", { class: "flow-branch-steps" }, this.steps(c.steps, c)))
    this.reg.steps[c.id] = box
    this.reg.branches.push({ element, route, index: k })
    return element
  }

  otherwiseBranch(route) {
    const key = ownerKey({ otherwise: route })
    const element = h("div", { class: "flow-branch flow-otherwise", "data-branch": key },
      h("div", { class: "surface flow-node flow-case", "data-step": key },
        h("div", { class: "flow-head" }, tag("Else"), h("h4", { text: "Everything else" }), this.kindsNote(taking, (trace) => trace.cases[route.id] === "otherwise")),
        this.end(key, !route.otherwise.length)),
      h("div", { class: "flow-branch-steps" }, this.steps(route.otherwise, { otherwise: route })))
    this.reg.branches.push({ element, route, index: route.cases.length })
    return element
  }

  // ---------- rules ----------

  rules(owner) {
    return h("ul", { class: "flow-rules" }, owner.rules.map((rule, k) => this.rule(owner, rule, k)))
  }

  rule(owner, rule, k) {
    const key = `${owner.id}.r${k}`
    const info = this.typeAcross(rule.value, (e) => e)
    const ops = Object.keys(Core.OPS).filter((op) => Core.OPS[op].types.includes(info.type))
    if (!ops.includes(rule.op)) ops.push(rule.op)
    const unary = Core.OPS[rule.op] && Core.OPS[rule.op].unary
    const listId = `seen-${key.replace(/\W/g, "-")}`
    const left = h("span", { class: "note flow-left-box" }), kind = this.kindFinder(rule), isList = rule.op === "is one of"
    const element = h("li", { class: "flow-rule", "data-rule": menuKey(rule), "data-path": norm(rule.value.path) },
      h("span", { class: "flow-rule-check" },
        this.pill(rule.value, { where: "rule", scope: (e) => e, path: norm(rule.value.path) }),
        selectField({ "aria-label": "Check", onchange: (e) => this.setOp(rule, e.target.value) }, ops.map((op) => h("option", { value: op, selected: op === rule.op, text: op }))),
        unary || isList ? null
          : [ textField({ class: "input-code flow-right", value: rule.right ?? "", "aria-label": "Value", list: listId, placeholder: "value", oninput: (e) => { rule.right = kind(e.target.value); this.editor.changed() } }),
            h("datalist", { id: listId }, this.seenValues(rule.value).map((value) => h("option", { value }))) ]),
      isList && h("textarea", { class: "input input-sm input-code flow-right", rows: "1", spellcheck: "false", "aria-label": "Value", placeholder: "one value on each line",
        text: Array.isArray(rule.right) ? listed(rule.right) : rule.right, oninput: (e) => { rule.right = valuesIn(e.target.value).map(kind); this.editor.changed() } }),
      left,
      h("span", { class: "actions flow-tools" },
        isList && iconButton("plus", "Add a value", { "data-menu": menuKey(rule), onclick: (e) => this.openValuesMenu(e.currentTarget, rule) }),
        iconButton("close", "Delete this rule", { onclick: () => { owner.rules.splice(owner.rules.indexOf(rule), 1); this.editor.changed({ rerender: true }) } })))
    this.reg.rules.push({ key, left })
    return element
  }

  // A check without a value keeps the one there was, for a person who only tries it. It stays in the rule, so it goes where the
  // draft goes, such as to another destination, or away and Back. So does a list, which another check reads as one text.
  setOp(rule, op) {
    const now = rule.right ?? rule.was, isList = Array.isArray(rule.was) && rule.was.join(", ") === now
    const was = rule.was = isList ? rule.was : now
    rule.op = op
    if (Core.OPS[op].unary) delete rule.right
    else if (Array.isArray(was)) rule.right = op === "is one of" ? was : was.join(", ")
    else rule.right = op !== "is one of" ? was ?? "" : was ? [ String(was) ] : []
    this.editor.changed({ rerender: true })
  }

  seenValues(value, most = 12, except = []) {
    const out = []
    for (const input of this.state.events) {
      const v = this.valueFor(value, input, input)
      if (v == null || typeof v === "object") continue
      if (![ ...out, ...except ].includes(String(v))) out.push(String(v))
      if (out.length >= most) break
    }
    return out
  }

  // Few keyboards have the "·" of "star · created". So what a person types for the kind of an event finds the one that has these
  // words. A kind of GitHub that has not come yet has its action after the first of them. The field keeps what the person typed.
  kindFinder({ value: { path }, op }) {
    if (path !== "event.kind" || ![ "is", "is not", "is one of" ].includes(op)) return (words) => words
    const { kinds } = this.editor.sourceOf().hints.starter, known = [ ...this.seenValues({ path, fns: [] }, MANY), ...(kinds || []) ]
    const bare = (words) => words.toLowerCase().split(/[\s·._-]+/).join(" ").trim()
    return (words) => known.find((one) => one === words) ?? known.find((one) => bare(one) === bare(words)) ?? (kinds ? words.replace(/^(\w+)[\s.-]+(\w.*)$/, "$1 · $2") : words)
  }

  // The values that the recent events have, but for those of the rule, for a list that a person makes longer.
  openValuesMenu(anchor, rule) {
    this.editor.popover.open(anchor, "Add a value", () => {
      const more = this.seenValues(rule.value, MANY, rule.right)
      return [
        menuHead(h("strong", { text: "Add a value" }), h("span", { class: "note", text: "From your recent events" })),
        ...more.map((value) => menuRow({ "data-value": value, onclick: (e) => this.pickValue(e.currentTarget, rule, value) }, h("span", { class: "editor-mono", text: value || '""' }))),
        !more.length && h("p", { class: "note", text: "The list has every value that came." })
      ].filter(Boolean)
    }, { focus: anchor.matches(":focus-visible") })
  }

  // The menu stays open for another one, and a person who picks with the keyboard stays in it, or in the list after the last one.
  pickValue(row, rule, value) {
    const goesOn = row.matches(":focus:not(:only-of-type)")
    this.addValue(rule, value)
    if (goesOn) row.focus()
    this.editor.popover.refresh()
  }

  // A rule from a field: "<field> is <its value in the selected event>", by the kind of the value.
  ruleFor(path) {
    const v = Core.read(this.editor.selectedEvent() || {}, path)
    const value = { path, fns: [] }
    if (typeof v === "boolean") return { value, op: v ? "is true" : "is false" }
    if (v == null) return { value, op: "is empty" }
    if (typeof v === "object") return { value, op: Object.keys(v).length ? "is not empty" : "is empty" }
    return { value, op: "is", right: String(v) }
  }

  addRule(owner, path) {
    const rule = this.ruleFor(path), same = rule.op === "is" && owner.rules.find((other) => other.value.path === path && takesValues(other))
    if (same) return this.addValue(same)
    owner.rules.push(rule)
    this.editor.changed({ rerender: true })
    this.reveal(this.reg.steps[owner.id].querySelector(".flow-rule:last-child"))
  }

  // No field has two values at once, so a second one joins the first. The browser writes it, so an undo takes it away, and it is
  // selected, so the next key replaces it. One that is there already leaves room for another.
  addValue(rule, own = Core.text(this.valueFor(rule.value, this.editor.selectedEvent()))) {
    if (rule.op === "is") this.setOp(rule, "is one of")
    const field = this.element.querySelector(`[data-rule="${menuKey(rule)}"] .flow-right`)
    const value = rule.right.includes(own) ? "" : listed([ own ])
    field.focus()
    field.setSelectionRange(field.value.length, field.value.length)
    document.execCommand("insertText", false, `${field.value && "\n"}${value}`)
    field.setSelectionRange(field.value.length - value.length, field.value.length)
  }

  // ---------- values ----------

  valueFor(value, scope, input = this.editor.selectedEvent()) {
    try { return Core.value(value, scope, this.edge, input) } catch { return undefined }
  }

  // The kind of a value: in the selected event, else in the first event that has it.
  typeAcross(value, scopeOf) {
    const { events, selected } = this.state
    for (const i of [ selected, ...events.keys() ]) {
      const input = events[i]
      if (!input) continue
      const v = this.valueFor(value, scopeOf(input), input)
      if (v != null) return { type: kindOf(v), date: isDate(v) }
    }
    return { type: "null", date: false }
  }

  // A Send the selected event does not reach shows the values of the first event that reaches it.
  sampleOf(stepId) {
    const { results, selected } = this.state
    const reaches = (r) => !!(r && r.trace && r.trace.steps[stepId] && r.trace.steps[stepId].reached)
    if (!stepId || reaches(results[selected])) return selected
    const i = results.findIndex(reaches)
    return i < 0 ? selected : i
  }

  sampleEvent(ctx) {
    return this.state.events[this.sampleOf(ctx && ctx.step)]
  }

  // ---------- pills ----------

  pill(value, ctx) {
    const element = h("button", { type: "button", class: "flow-pill", "data-path": ctx.path, "data-menu": menuKey(value), onmousedown: (e) => e.preventDefault(), onclick: (e) => this.openPillMenu(e.currentTarget, value, ctx) })
    this.reg.pills.push({ element, value, ctx })
    return element
  }

  pillLabel(value, ctx) {
    const fns = (value.fns || []).map((f) => (FN_SHORT[f.fn] ? FN_SHORT[f.fn](f) : this.destination.fns[f.fn].short)).join(" · ")
    const name = ctx.item ? (value.path === "" ? "item" : value.path) : shortPath(value.path)
    return { name, fns }
  }

  // ---------- texts with pills ----------

  textRow(parts, ctx) {
    const row = h("div", { class: "input flow-text", "data-row": ctx.key, "data-drop": "text" })
    row.parts = parts
    row.ctx = ctx
    parts.forEach((part, i) => {
      if (part.t === "text") row.append(this.gap(parts, i, ctx))
      else if (part.t === "value") row.append(this.pill(part.value, { ...ctx, where: ctx.item ? "item" : "text", path: ctx.item ? ctx.path + (part.value.path ? "." + norm(part.value.path) : "") : norm(part.value.path), parts, index: i }))
      else if (part.t === "token") row.append(this.token(parts, i, ctx))
      else if (part.t === "each") row.append(this.each(parts, i, ctx))
    })
    // An empty text shows a hint, also once the user clears it.
    const hint = ctx.item ? "Drag a field of each item here, or add one with +" : ctx.hint || "Write the message, or drag a field here."
    const showHint = () => {
      if (parts.every((part) => part.t === "text" && part.text === "")) row.dataset.empty = hint
      else delete row.dataset.empty
    }
    showHint()
    row.addEventListener("input", showHint)
    row.addEventListener("pointerdown", (e) => {
      row.removeAttribute("data-all")
      const inText = e.target.parentElement === row && e.target.matches(".flow-gap")
      if (e.target !== row && !inText) return
      const beside = besidePill(row, e.clientX, e.clientY) // The text of the next line can cover the end of the margin
      if (inText && !beside) return
      e.preventDefault()
      const gaps = row.querySelectorAll(":scope > .flow-gap:not([hidden])")
      const last = gaps[gaps.length - 1]
      const [ gap, offset ] = beside ?? [ last, last?.textContent.length ]
      if (gap) placeCaret(gap, offset)
    })
    return row
  }

  // A text and an <img> without width, which holds an empty last line. Without it, a browser puts a second line break into
  // the text for that, or a <br>, and can lose the caret there.
  gap(parts, i, ctx) {
    const part = parts[i]
    const element = h("span", { class: "flow-gap", contenteditable: "plaintext-only", spellcheck: "false", "data-i": i, role: "textbox", "aria-multiline": "true", "aria-label": ctx.item ? "Text of each line" : ctx.label && ctx.label !== "Text" ? ctx.label : "Message text" },
      part.text || null)
    const end = h("img", { alt: "" })
    const hold = () => {
      element.querySelectorAll("br").forEach((br) => br.remove()) // WebKit leaves one when a menu cuts all, the <img> too
      if (element.lastChild !== end) element.append(end)
      element.toggleAttribute("data-blank", part.text === "")
    }
    hold()
    this.selectAll(element, parts, part)
    const drawCaret = () => { if (!part.text) getSelection().collapse(element, 0) } // WebKit draws none where the <img> just went
    element.addEventListener("input", (e) => {
      part.text = element.textContent
      hold()
      if (e.inputType !== "deleteCompositionText") drawCaret() // Its letter comes next, and WebKit undoes both in one step
      this.editor.changed()
    })
    element.addEventListener("compositionend", drawCaret)
    element.addEventListener("beforeinput", (e) => {
      if (e.inputType.startsWith("insert")) element.removeAttribute("data-blank")
      if (e.inputType.endsWith("Forward") && getSelection().type === "Caret" && caretOffset(element) === part.text.length) e.preventDefault()
    })
    element.addEventListener("keydown", (e) => {
      if (this.editor.popover.isOpen && ![ "Shift", "Meta", "Control", "Alt", "Escape", "Tab" ].includes(e.key)) this.editor.popover.close()
      if (e.keyCode === INPUT_METHOD) return
      if (e.key === "Enter") {
        e.preventDefault()
        element.removeAttribute("data-blank")
        document.execCommand("insertText", false, "\n")
      } else if (e.key === "Backspace" && parts.indexOf(part) > 0 && caretOffset(element) === 0 && getSelection().type === "Caret") {
        e.preventDefault()
        this.removePart(parts, parts.indexOf(part) - 1, ctx.key)
      }
    })
    return element
  }

  // Select All in a text takes the whole message, with its fields. A browser selects only the text with the caret, so what
  // the person does to that text goes for all around it. The rest is only hidden, so the browser keeps its undo and redo for
  // all of it, and the text tells which message they have reached, the old one or the new one.
  selectAll(element, parts, part) {
    const oldTexts = new Set([ part.text ])
    const newTexts = new Set()
    let old = null
    const row = () => element.parentElement
    const isAll = () => row().hasAttribute("data-all")
    const mark = (all) => row().toggleAttribute("data-all", all)
    // What draws the flow again, such as a new field, ends the undo. Then "Back to your draft" still has the old message.
    const show = (isOld) => {
      if (isOld) this.editor.history.drop(old.work)
      else old.work = this.editor.history.keep()
      for (const other of row().children) other.hidden = !isOld && other !== element
      parts.splice(0, parts.length, ...(isOld ? old.parts : [ part ]))
      element.dataset.i = parts.indexOf(part)
    }
    const leadsToOld = (inputType, isOld) => {
      const text = element.textContent
      if (oldTexts.has(text) !== newTexts.has(text)) return oldTexts.has(text)
      if (inputType === "historyRedo") return isOld && part.text !== old.text
      return isOld || (text === old.text && (!text || getSelection().type === "Range")) // the browser selects again what was selected
    }
    const input = (inputType) => element.dispatchEvent(new InputEvent("input", { bubbles: true, inputType }))
    const clear = () => part.text ? document.execCommand("delete") : input("deleteContentBackward")

    element.addEventListener("keydown", (e) => {
      if (e.keyCode === INPUT_METHOD) return
      if (isCommand(e, "a")) {
        mark(parts.length > 1)
        if (!part.text) e.preventDefault()
      } else if (isAll() && [ "Backspace", "Delete" ].includes(e.key)) {
        e.preventDefault()
        e.stopImmediatePropagation()
        clear()
      } else if (isCommand(e, "z") && parts.length === 1 && old?.text === "" && !part.text && newTexts.size === 1) { // the browser has nothing to undo
        e.preventDefault()
        input("historyUndo")
      } else if (/^(Arrow|Home|End|Page|Escape|Tab)/.test(e.key) || (isMac && e.ctrlKey && e.key.length === 1)) mark(false)
    })
    element.addEventListener("input", ({ inputType }) => {
      const text = element.textContent
      const wasAll = isAll()
      mark(false)
      if (inputType.startsWith("history")) {
        const wasOld = parts.length > 1
        if (!old || leadsToOld(inputType, wasOld) === wasOld) return
        show(!wasOld)
        if (wasOld || text !== old.text) return
        mark(true)
        getSelection().selectAllChildren(element) // Chrome selects a part of it after a composed syllable
      } else if (wasAll) {
        old = { parts: [ ...parts ], text: part.text }
        newTexts.clear()
        newTexts.add(text)
        show(false)
      } else if (parts.length > 1) {
        oldTexts.add(text)
        newTexts.clear()
      } else newTexts.add(text)
    })
    for (const type of [ "copy", "cut" ]) element.addEventListener(type, (e) => {
      if (!isAll()) return
      e.preventDefault()
      e.clipboardData.setData("text/plain", [ ...row().children ].map((child) => (child.querySelector(".flow-pill-text") ?? child).textContent).join(""))
      if (type === "cut") clear()
    })
    element.addEventListener("blur", () => { if (element.isConnected) mark(false) })
  }

  token(parts, i, ctx) {
    const info = this.destination.call(parts[i].token)
    return h("button", { type: "button", class: "flow-pill flow-token", title: info.hint, onmousedown: (e) => e.preventDefault(),
      onclick: (e) => this.editor.popover.open(e.currentTarget, info.label, () => [
        menuHead(h("strong", { text: info.label }), h("span", { class: "note", text: info.hint })),
        menuRow({ onclick: () => { this.editor.popover.close(); this.removePart(parts, i, ctx.key) } }, "Remove")
      ]) }, info.label)
  }

  // The calls that a destination has a word for, and a box for the ID of anybody else there.
  mentionButton(step) {
    const { tokens, ids } = this.destination, { popover } = this.editor
    const row = `${step.id}.${this.destination.main}`
    return button("@", { "aria-label": "Insert a mention", title: "Insert a mention", variant: "ghost", class: "flow-mention", onmousedown: (e) => e.preventDefault(), onclick: (e) => {
      const at = this.lastGapIn(row)
      const put = (token) => { popover.close(); this.insertAt(row, { t: "token", token }, at) }
      const box = textField({ class: "input-code", "aria-label": ids.name, "aria-describedby": "flow-id-help", placeholder: ids.name, autocomplete: "off", autocapitalize: "off", onkeydown: (e) => { if (e.key === "Enter") insert() } })
      const wrong = h("div", { class: "field-error", role: "alert", hidden: true })
      const insert = () => {
        const id = box.value.trim()
        if (ids.form.test(id)) return put(id)
        wrong.replaceChildren(...fault(`This is not a ${ids.name}. ${ids.rule}, like ${ids.like}.`))
        wrong.hidden = false
        box.setAttribute("aria-invalid", "true")
        box.focus()
      }
      popover.open(e.currentTarget, "Insert a mention", () => [
        menuHead(h("strong", { text: "Insert a mention" })),
        ...Object.entries(tokens).map(([ name, { label, hint } ]) => menuRow({ "data-token": name, onclick: () => put(name) }, twoLines(label, hint))),
        h("div", { class: "flow-id" }, twoLines(ids.whose, `Notifies only them, by their ${ids.name}`), h("div", { class: "editor-menu-field" }, box, button("Insert", { onclick: insert })),
          wrong, h("p", { class: "note", id: "flow-id-help", text: ids.where }))
      ], { focus: e.currentTarget.matches(":focus-visible") })
    } })
  }

  each(parts, i, ctx) {
    const part = parts[i]
    const listPath = ctx.item ? ctx.path + (part.list.path ? "." + norm(part.list.path) : "") : norm(part.list.path)
    const key = `${ctx.key}.${i}`
    const items = (e) => Core.list(this.valueFor(part.list, ctx.scope(e), e)), firstItem = (e) => items(e)[0]
    const n = h("span", { class: "note" })
    this.reg.eachCounts.push({ element: n, list: part.list, scope: ctx.scope, step: ctx.step })
    return h("div", { class: "flow-each", "data-each": key },
      h("div", { class: "flow-each-head" },
        h("span", { class: "flow-each-title", text: "For each" }),
        this.pill(part.list, { ...ctx, where: "list", path: listPath, parts, index: i }), n,
        this.headTools(iconButton("plus", "Add a field of each item", { onmousedown: (e) => e.preventDefault(), onclick: (e) => this.openFieldPicker(e.currentTarget, { title: "Add a field of each item", item: firstItem, step: ctx.step, pick: (path) => this.insertAt(key, valuePart(path), this.lastGapIn(key)) }) }),
          iconButton("close", "Stop repeating", { onclick: () => this.removePart(parts, i, ctx.key) }))),
      h("div", { class: "flow-each-head" },
        h("label", { class: "flow-each-setting" }, h("span", { class: "note", text: "at most" }), textField({ type: "number", min: "1", value: part.most ?? "", placeholder: "all", oninput: (e) => this.setMost(part, e.target) })),
        h("label", { class: "flow-each-setting" }, h("span", { class: "note", text: "joined by" }), selectField({ onchange: (e) => { part.sep = e.target.value; this.editor.changed() } },
          SEPARATORS.map(([ value, label ]) => h("option", { value, selected: part.sep === value, text: label }))))),
      this.textRow(part.parts, { key, step: ctx.step, scope: firstItem, items, item: true, path: listPath + ".*", listPath }))
  }

  // What is not a number leaves the box without a value, but not empty. It goes in as 0, which the flow refuses.
  setMost(part, box) {
    if (box.value || box.validity.badInput) part.most = Number(box.value)
    else delete part.most
    this.editor.changed()
  }

  // ---------- the caret ----------

  caretNow() {
    const gap = document.activeElement
    if (!gap || !gap.classList || !gap.classList.contains("flow-gap") || !this.element.contains(gap)) return null
    return { row: gap.parentElement.dataset.row, i: Number(gap.dataset.i), offset: caretOffset(gap) }
  }

  lastGapIn(row) {
    return this.lastCaret && this.lastCaret.row === row ? this.lastCaret : null
  }

  focusGap(row, i, offset = 0, options) {
    const element = this.element.querySelector(`.flow-text[data-row="${CSS.escape(row)}"]`)
    const gap = element && element.querySelector(`:scope > .flow-gap[data-i="${i}"]`)
    if (gap) placeCaret(gap, offset, options)
  }

  removePart(parts, i, row) {
    parts.splice(i, 1)
    parts.splice(0, parts.length, ...normText(parts))
    const at = Math.max(0, i - 1)
    const offset = parts[at] && parts[at].t === "text" ? parts[at].text.length : 0
    this.editor.changed({ rerender: true })
    if (row) this.focusGap(row, at, offset)
  }

  // Puts a part into a text at a gap and an offset, by default at the end.
  insertAt(row, part, at) {
    const element = this.element.querySelector(`.flow-text[data-row="${CSS.escape(row)}"]`)
    if (!element) return null
    const parts = element.parts
    const i = at && at.i != null && parts[at.i] && parts[at.i].t === "text" ? at.i : parts.length - 1
    const text = parts[i].text
    const offset = at && at.offset >= 0 && at.i === i ? Math.min(Math.max(at.offset, 0), text.length) : text.length
    const before = { t: "text", text: text.slice(0, offset) }
    if (part.t === "token" && !startsWord([ ...parts.slice(0, i), before ])) before.text += " "
    parts.splice(i, 1, before, part, { t: "text", text: text.slice(offset) })
    this.editor.changed({ rerender: true })
    this.focusGap(row, i + 2, 0)
    return { parts, index: i + 1 }
  }

  // ---------- adding and deleting steps ----------

  make(type, rest) {
    const id = nextId(this.flow, "s")
    if (type === "filter") return { id, type, match: "all", rules: [] }
    if (type === "send") return { id, type, fields: Object.fromEntries(this.destination.fields.map(({ name }) => [ name, normText([]) ])) }
    return { id, type, cases: [], otherwise: rest }
  }

  // The + that the person pressed stays above the new step, and keeps the focus.
  addStep(type, list, index, between) {
    const step = this.make(type, [])
    between.dataset.next = step.id
    if (type === "route") step.otherwise = list.splice(index, list.length - index)
    list.splice(index, 0, step)
    this.editor.changed({ rerender: true })
    this.reveal(this.reg.steps[step.id])
  }

  // Deleting a Route gives the steps of "Everything else" back to the flow, the reverse of adding it.
  deleteStep(step, list) {
    const i = list.indexOf(step)
    if (step.type === "route") list.splice(i, 1, ...step.otherwise)
    else list.splice(i, 1)
    this.editor.changed({ rerender: true })
  }

  addCase(route, rules, label) {
    const id = nextId(this.flow, "c")
    route.cases.push({ id, label, match: "all", rules, steps: [ this.make("send") ] })
    this.editor.changed({ rerender: true })
    this.reveal(this.reg.steps[id])
    return this.reg.steps[id]
  }

  // ---------- the run of the selected event, painted on the flow ----------

  paint() {
    if (!this.reg) return
    const { state } = this
    const all = state.results
    const result = all[state.selected]
    const trace = (result && result.trace) || { steps: {}, rules: {}, cases: {}, stop: null }
    const preview = trace.preview || { rules: {} }
    const input = this.editor.selectedEvent()
    const reached = (id) => !!(trace.steps[id] && trace.steps[id].reached)
    this.body.classList.toggle("flow-paths", state.pills === "paths")

    for (const [ id, element ] of Object.entries(this.reg.steps)) element.classList.toggle("is-idle", !!input && !reached(id))
    for (const { element, route, index } of this.reg.branches) {
      const taken = trace.cases[route.id] === (route.cases[index]?.id ?? "otherwise")
      element.classList.toggle("is-taken", taken)
      element.firstElementChild.classList.toggle("is-idle", !!input && !taken)
    }
    const ran = new Map(state.events.map((event, i) => [ event, all[i]?.trace ]))
    for (const { element, says, holds } of this.reg.kinds) {
      const held = (event) => ran.get(event) && holds(ran.get(event)) // not false for one that did not get here
      const { text, title, warns } = all.length ? says(state.groups, held, () => this.editor.going.filter((event) => held(event) === false)) : { text: "", title: "" }
      element.title = title
      element.replaceChildren(warns ? warning(text) : text)
    }
    for (const rule of this.reg.rules) {
      const live = trace.rules[rule.key]
      const seen = live || preview.rules[rule.key]
      const [ name, label, kind ] = live ? (live.ok ? [ "passes", "Matches this event", "ok" ] : [ "skipped", "Does not match this event", "no" ]) : [ null, "Not checked for this event: the run did not get here", "unchecked" ]
      const shown = seen && show(seen.left, this.destination, 24)
      rule.left.title = shown ? `This event: ${shown.title}` : ""
      rule.left.replaceChildren(...(input ? [
        h("span", { class: `flow-mark flow-mark-${kind}`, title: label }, name ? mark(name, label) : h("span", { class: "flow-dot", role: "img", "aria-label": label })),
        shown && h("span", { text: "this event:" }), shown && h("span", { class: `flow-left flow-kind-${shown.kind}`, text: shown.text })
      ].filter(Boolean) : []))
    }
    for (const sample of this.reg.samples) {
      const i = this.sampleOf(sample.step)
      const other = state.events[i]
      sample.element.textContent = i === state.selected || !other ? "" : `values from #${other.event.id}`
      sample.element.title = i === state.selected || !other ? "" : `The selected event does not reach this Send, so its pills show #${other.event.id} (${this.editor.describe(other)}), the first event that does.`
    }
    for (const pill of this.reg.pills) {
      const event = this.sampleEvent(pill.ctx) || input
      const value = event ? this.valueFor(pill.value, pill.ctx.scope(event), event) : undefined
      const label = this.pillLabel(pill.value, pill.ctx)
      const named = state.pills === "paths" || pill.ctx.where === "rule" || pill.ctx.where === "list" || !event
      if (named) {
        pill.element.className = `flow-pill flow-pill-name${pill.ctx.where === "list" ? " flow-pill-list" : ""}`
        pill.element.replaceChildren(...[ h("span", { class: "flow-pill-text", text: label.name }), label.fns && h("span", { class: "note", text: label.fns }) ].filter(Boolean))
      } else {
        const shown = show(value, this.destination, 40)
        pill.element.className = `flow-pill flow-kind-${shown.kind}`
        pill.element.replaceChildren(...[ h("span", { class: "flow-pill-text", text: shown.text }), label.fns && h("span", { class: "note", title: label.fns, text: "ƒ" }) ].filter(Boolean))
      }
      const long = show(value, this.destination, 300)
      pill.element.title = `${pill.ctx.item ? "Each item's " : ""}${label.name}${label.fns ? " · " + label.fns : ""}\n${event && event !== input ? `From #${event.event.id}: ` : ""}${pill.ctx.item ? "first item: " : ""}${event ? long.title : ""}\nClick for formats.`
    }
    for (const c of this.reg.eachCounts) {
      const event = this.state.events[this.sampleOf(c.step)]
      const n = event ? Core.list(this.valueFor(c.list, c.scope(event), event)).length : 0
      c.element.textContent = event ? `${n} item${n === 1 ? "" : "s"}` : ""
    }
    this.paintEnd(result, trace)
  }

  // How the run of the event ended, in the step where it did.
  paintEnd(result, trace) {
    const { ends } = this.reg
    for (const { element, skips } of Object.values(ends)) element.replaceChildren(...(skips ? [ h("p", { class: "note", text: "No Send comes after this, so postie sends nothing." }) ] : []))
    if (!result) return
    const { step = Object.keys(trace.steps).at(-1), at } = trace.stop ?? {}
    const route = this.flow.steps.find(({ type }) => type === "route")
    const unsent = { end: this.flow.steps, otherwise: route?.otherwise, case: route?.cases.find(({ id }) => id === step)?.steps }[at]
    const [ key, state ] = result.status === "send" ? [ step, badge("sends") ]
      : result.status === "error" ? [ step, h("p", { class: "field-error" }, ...fault(`Error: ${result.message}`)) ]
      : at === "filter" ? [ step, badge("skipped", "Skipped here") ]
      : at === "end" || unsent.length ? [ unsent.at(-1)?.id, badge("skipped", "Skipped at the end: no Send") ]
      : [ at === "otherwise" ? `${step}:otherwise` : step, badge("skipped", "Skipped here: no Send") ]
    ;(ends[key] ?? ends.webhook).element.replaceChildren(state)
  }

  // ---------- menus ----------

  // "+" between two steps: a Filter, a Route or a Send, where each can go.
  openAddMenu(anchor, list, index, owner) {
    const endsAfter = list.slice(index).some(isEnd)
    const options = [ [ "filter", "Only continue if", "Skip the events that do not match its rules." ] ]
    if (owner === null && !list.some((step) => step.type === "route")) options.push([ "route", "Route", endsAfter ? "Different messages for different events. The steps below move to Everything else." : "Different messages for different events." ])
    if (!endsAfter) options.push([ "send", `Send to ${this.destination.title}`, this.destination.words.send ])
    this.editor.popover.open(anchor, "Add a step", () => [
      menuHead(h("strong", { text: "Add a step" })),
      ...options.map(([ type, title, hint ]) => menuRow({ "data-add": type, onclick: () => { this.editor.popover.close(); this.addStep(type, list, index, anchor.parentElement) } },
        twoLines(title, hint)))
    ], { focus: anchor.matches(":focus-visible") })
  }

  // "+ Case": the values of a field in the recent events.
  caseFields() {
    const hinted = this.editor.sourceOf().hints.cases
    const distinct = {}
    const walk = (v, path, depth) => {
      if (depth > 4) return
      if (v && typeof v === "object" && !Array.isArray(v)) {
        for (const key of Object.keys(v).filter(readableKey)) walk(v[key], `${path}.${key}`, depth + 1)
        return
      }
      if (Array.isArray(v) || v === undefined) return
      ;(distinct[path] ||= new Set()).add(Core.text(v))
    }
    for (const input of this.state.events) { walk(input.body, "body", 1); walk(input.headers, "headers", 1); walk(input.event.kind, "event.kind", 1) }
    // Few values make cases, and so does a field that names the kind of each event, however many kinds there are.
    const names = (path) => this.state.groups.every(({ topic, events }) => !topic || events.every((input) => topic.split(" · ").includes(Core.text(Core.read(input, path)))))
    const others = Object.keys(distinct).filter((path) => !hinted.includes(path) && distinct[path].size > 1 && (distinct[path].size <= 12 || names(path)))
      .sort((a, b) => distinct[a].size - distinct[b].size || a.localeCompare(b))
    return { hints: hinted.filter((path) => distinct[path] && distinct[path].size > 1), others }
  }

  openCaseMenu(anchor, route) {
    const fields = this.caseFields()
    if (this.caseField === undefined || ![ ...fields.hints, ...fields.others ].includes(this.caseField)) this.caseField = fields.hints[0] || ""
    const source = this.editor.sourceOf()
    this.editor.popover.open(anchor, "Add a case", () => {
      const path = this.caseField
      const select = selectField({ "aria-label": "Field", onchange: (e) => { this.caseField = e.target.value; this.editor.popover.refresh() } },
        h("option", { value: "", selected: !path, text: "Pick a field…" }),
        fields.hints.length ? h("optgroup", { label: `Suggested for ${source.title}` }, fields.hints.map((p) => h("option", { value: p, selected: p === path, text: shortPath(p) }))) : null,
        fields.others.length ? h("optgroup", { label: "Fields that vary in your events" }, fields.others.map((p) => h("option", { value: p, selected: p === path, text: shortPath(p) }))) : null)
      const rows = []
      if (path) {
        const values = new Set(this.state.events.map((input) => Core.read(input, path)).filter((v) => v !== undefined && !(v && typeof v === "object")).map(Core.text))
        const taken = new Set(route.cases.filter((c) => c.rules.length && takesValues(c.rules[0]) && c.rules[0].value.path === path).flatMap((c) => c.rules[0].right))
        for (const value of values) {
          const added = taken.has(value)
          rows.push(menuRow({ disabled: added, "data-value": value, onclick: () => { this.addCase(route, [ { value: { path, fns: [] }, op: "is", right: value } ], value); this.editor.popover.refresh() } },
            h("span", null, h("span", { class: "editor-mono", text: shortPath(path) }), " is ", h("strong", { text: value || '""' })),
            added && h("span", { class: "note", text: "added" })))
        }
      }
      if (!rows.length) rows.push(h("p", { class: "note", text: path ? "No event has a value here." : this.state.events.length ? "Pick a field to see the values your recent events have." : "Cases are suggested from the recent events. This source has none." }))
      return [
        menuHead(h("strong", { text: "Add a case" }), h("span", { class: "note", text: "From your recent events" })),
        h("label", { class: "editor-menu-field" }, "Values of ", select),
        ...rows,
        h("hr"),
        menuRow({ onclick: () => { this.editor.popover.close(); this.focusRuleButton(this.addCase(route, [], "")) } }, "Empty case: write its rules")
      ]
    }, { focus: anchor.matches(":focus-visible") })
  }

  // A searchable list of fields with their values, for "+ Rule" and what adds a field to a text.
  openFieldPicker(anchor, options) {
    let query = ""
    this.editor.popover.open(anchor, options.title, () => {
      const input = options.step ? this.sampleEvent(options) : this.editor.selectedEvent()
      let rows = []
      if (input && options.item) {
        const item = options.item(input)
        rows = fieldsOf(item, "", item != null && typeof item !== "object" ? [ { path: "", value: item } ] : [])
      } else if (input) rows = ROOTS.flatMap((key) => fieldsOf(input[key], key))
      if (query) rows = rows.filter((row) => row.path.toLowerCase().includes(query.toLowerCase()))
      const search = textField({ class: "flow-search", type: "search", placeholder: "Search fields", value: query, "aria-label": "Search fields",
        oninput: (e) => {
          query = e.target.value
          const at = e.target.selectionStart
          this.editor.popover.refresh()
          this.editor.popover.element.querySelector(".flow-search").setSelectionRange(at, at)
        } })
      const found = rows.slice(0, 120).map(({ path, value }) => menuRow({ "data-field": path, onclick: () => { this.editor.popover.close(); options.pick(path) } },
        h("span", { class: "editor-mono", text: options.item ? path || "the item itself" : shortPath(path) }), h("span", { class: "note flow-field-value", text: show(value, this.destination, 28).text })))
      if (!rows.length) found.push(h("p", { class: "note", text: input ? "No field matches." : "Fields come from the recent events. This source has none." }))
      return [ menuHead(h("strong", { text: options.title })), search, ...found ]
    }, { focus: true })
  }

  // The formats of a pill, each with its result for the event, and the applied ones with their settings.
  openPillMenu(anchor, value, ctx) {
    const event = () => this.sampleEvent(ctx) || this.editor.selectedEvent()
    const result = (fns) => { const e = event(); return e ? this.valueFor({ path: value.path, fns }, ctx.scope(e), e) : undefined }
    const change = (fn) => { fn(); this.editor.changed({ rerender: true }); this.editor.popover.refresh() }
    const isCore = (name) => Object.hasOwn(Core.FNS, name)
    this.editor.popover.open(anchor, "Formats", () => {
      const current = show(result(value.fns), this.destination, 48)
      const label = this.pillLabel(value, ctx)
      const out = [ menuHead(h("span", { class: "editor-mono", text: (ctx.item ? "each item's " : "") + label.name }), h("span", { class: `flow-result flow-kind-${current.kind}`, text: current.text })) ]
      if (event() && event() !== this.editor.selectedEvent()) out.push(h("p", { class: "note", text: `Results for #${event().event.id}, the first event that reaches this Send.` }))
      if (value.fns.length) {
        out.push(h("p", { class: "label", text: "Applied, in order" }))
        value.fns.forEach((f, j) => out.push(this.appliedRow(value, f, j, change, ctx)))
      }
      // Text formats work on the value, so they go before a format of the destination (a link or a local
      // time), whose result is its markup. Each offer shows the result it would give.
      let k = value.fns.findIndex((f) => !isCore(f.fn))
      if (k < 0) k = value.fns.length
      const plain = value.fns.slice(0, k)
      const base = result(plain)
      const info = this.typeAcross({ path: value.path, fns: plain }, (e) => ctx.scope(e))
      const has = (name) => value.fns.some((f) => f.fn === name)
      const ended = k < value.fns.length
      const offers = []
      const add = (title, f, group) => {
        if (![ "replace", "after", "before" ].includes(f.fn) && has(f.fn)) return
        if (!isCore(f.fn) && ended) return
        const at = isCore(f.fn) ? k : value.fns.length
        const fns = [ ...value.fns.slice(0, at), f, ...value.fns.slice(at) ]
        const shown = show(result(fns), this.destination, 30)
        offers.push({ group, row: menuRow({ "data-fn": f.fn, onclick: () => change(() => value.fns.splice(at, 0, f)) }, h("span", { text: title }), h("span", { class: `flow-result flow-kind-${shown.kind}`, text: shown.text })) })
      }
      const type = info.type
      const sample = Core.text(base)
      if (type === "list") add("Count", { fn: "count" }, "Format")
      if (type === "text" || type === "number") add("First 7 characters", { fn: "first", n: 7 }, "Format")
      if (type === "text") {
        if (this.hasLines({ path: value.path, fns: plain }, ctx)) add("First line", { fn: "line" }, "Format")
        const prefix = this.sharedPrefix(sample, { path: value.path, fns: plain }, ctx)
        add(prefix ? `Text after "${prefix}"` : "Text after…", { fn: "after", find: prefix }, "Format")
        add("Text before the first space", { fn: "before", find: " " }, "Format")
        add("Replace…", { fn: "replace", find: "", with: "" }, "Format")
        add("UPPER CASE", { fn: "upper" }, "Format")
        add("lower case", { fn: "lower" }, "Format")
      }
      if (ctx.where !== "list") add("If empty, use…", { fn: "fallback", value: "none" }, "Format")
      if (info.date) {
        for (const [ style, title ] of STYLES) add(title, { fn: "date", style }, "Date")
      }
      const urls = ctx.where === "list" ? [] : this.urlCandidates(value.path, ctx)
      for (const [ name, def ] of Object.entries(this.destination.fns)) {
        const offer = def.offer({ type, date: info.date, urls, name: (path) => (ctx.item ? path : shortPath(path)) })
        if (offer) add(offer.title, { fn: name, ...offer.args }, this.destination.title)
      }
      let group = null
      for (const offer of offers) {
        if (offer.group !== group) out.push(h("p", { class: "label", text: group = offer.group }))
        out.push(offer.row)
      }
      if (ctx.where === "text" && type === "list") {
        out.push(h("p", { class: "label", text: "List" }))
        out.push(menuRow({ "data-fn": "each", onclick: () => { this.editor.popover.close(); this.toEach(ctx) } },
          h("span", { text: "For each item, one line" }), h("span", { class: "flow-result flow-kind-list", text: current.text })))
      }
      if (ctx.where === "text" || ctx.where === "item") out.push(h("hr"), menuRow({ onclick: () => { this.editor.popover.close(); this.removePart(ctx.parts, ctx.index, ctx.key) } }, "Remove this pill"))
      return out
    }, { focus: anchor.matches(":focus-visible") })
  }

  // Whether the value has several lines in any recent event, and in any item of its list.
  hasLines(value, { scope, items = (e) => [ scope(e) ] }) {
    return this.state.events.some((e) => items(e).some((item) => /[\r\n]/.test(Core.text(this.valueFor(value, item, e)))))
  }

  // "Text after" offers the longest start, up to a "/", that at least half of the recent values
  // share: "refs/heads/" for the refs of pushes, whatever the branch of the selected event.
  sharedPrefix(sample, value, ctx) {
    const texts = this.state.events.map((e) => this.valueFor(value, ctx.scope(e), e)).filter((v) => typeof v === "string")
    let prefix = ""
    for (let at = sample.indexOf("/"); at > 0; at = sample.indexOf("/", at + 1)) {
      const start = sample.slice(0, at + 1)
      if (texts.filter((text) => text.startsWith(start)).length * 2 >= texts.length) prefix = start
    }
    return prefix
  }

  appliedRow(value, f, j, change, ctx) {
    const def = Core.fnOf(f.fn, this.edge)
    const set = (key) => (e) => { f[key] = e.target.type === "number" ? Number(e.target.value) : e.target.value; this.editor.changed() }
    const arg = (key, label, type = "text") => textField({ class: "input-code", type, value: f[key] ?? "", "aria-label": label, min: type === "number" ? "1" : null, oninput: set(key) })
    let args
    if (f.fn === "first") args = h("span", { class: "flow-args" }, "First ", arg("n", "Characters", "number"), " characters")
    else if (f.fn === "after" || f.fn === "before") args = h("span", { class: "flow-args" }, f.fn === "after" ? "Text after " : "Text before ", arg("find", "Text to find"))
    else if (f.fn === "replace") args = h("span", { class: "flow-args" }, "Replace ", arg("find", "Text to find"), " with ", arg("with", "Replacement"))
    else if (f.fn === "fallback") args = h("span", { class: "flow-args" }, "If empty, use ", arg("value", "Text if empty"))
    else if (f.fn === "date") {
      args = selectField({ "aria-label": "Date style", onchange: (e) => change(() => { f.style = e.target.value }) },
        STYLES.map(([ style, title ]) => h("option", { value: style, selected: f.style === style, text: title })))
    } else if (f.fn === "link") {
      const urls = this.urlCandidates(value.path, ctx)
      if (!urls.includes(f.url.path)) urls.push(f.url.path)
      args = h("span", { class: "flow-args" }, "Link to ",
        selectField({ "aria-label": "URL", onchange: (e) => change(() => { f.url = { path: e.target.value, fns: [] } }) },
          urls.map((path) => h("option", { value: path, selected: path === f.url.path, text: path === "" ? "the item" : /^(body|headers)\./.test(path) ? shortPath(path) : path }))),
        " shown as ", textField({ class: "input-code", value: f.text ?? "", placeholder: "the value", "aria-label": "Link text",
          oninput: (e) => { if (e.target.value) f.text = e.target.value; else delete f.text; this.editor.changed() } }))
    } else args = h("span", { class: "flow-args", text: def && def.label ? def.label(f) : def ? def.title : f.fn })
    return h("div", { class: "editor-menu-applied", "data-applied": f.fn }, args, iconButton("close", "Remove this format", { onclick: () => change(() => value.fns.splice(j, 1)) }))
  }

  // URL fields near a pill: its siblings first, then the rest, those for a person before url.
  urlCandidates(path, ctx) {
    const event = this.sampleEvent(ctx) || this.editor.selectedEvent()
    if (!event) return []
    const root = ctx.item ? ctx.scope(event) : event
    const all = fieldsOf(root).filter((row) => typeof row.value === "string" && /^https?:\/\//.test(row.value)).map((row) => row.path)
    const parent = Core.segments(path).slice(0, -1).join(".")
    const rank = (p) => (Core.segments(p).slice(0, -1).join(".") === parent ? 0 : 2) + (/html_url$|^event\.link$/.test(p) ? 0 : /(^|\.)url$/.test(p) ? 0.5 : 1)
    return all.sort((a, b) => rank(a) - rank(b) || a.length - b.length)
  }

  // A list pill becomes "For each item, one line" on a line of its own. A person reads the first items of a long list, and a
  // program reads them all.
  toEach(ctx) {
    const { parts, index: i } = ctx
    parts[i] = { t: "each", list: parts[i].value, sep: "\n", ...(this.destination.forProgram ? {} : { most: 10 }), parts: [ { t: "text", text: "" } ] }
    const before = parts.slice(0, i).some((part) => part.t !== "text" || part.text !== "")
    if (before && parts[i - 1].t === "text" && !parts[i - 1].text.endsWith("\n")) parts[i - 1].text += "\n"
    this.editor.inputPane.expandTo(ctx.path)
    this.editor.changed({ rerender: true })
    this.focusGap(`${ctx.key}.${i}`, 0, 0)
  }

  // ---------- a field dropped from the Input tree ----------

  listen() {
    const target = (e) => {
      if (!this.editor.draggedField(e)) return null
      const row = e.target.closest(".flow-text")
      if (row) return { kind: "text", element: row }
      const rules = e.target.closest('[data-drop="rules"]')
      if (rules) return { kind: "rules", element: rules }
      const route = e.target.closest('[data-drop="case"]')
      return route ? { kind: "case", element: route } : null
    }
    const mark = (found) => {
      for (const element of this.element.querySelectorAll(".is-drop-target")) element.classList.remove("is-drop-target")
      if (found) found.element.classList.add("is-drop-target")
    }
    this.element.addEventListener("dragover", (e) => {
      const found = target(e)
      mark(found)
      if (!found) return
      e.preventDefault()
      e.dataTransfer.dropEffect = "copy"
    })
    this.element.addEventListener("dragleave", (e) => { if (!this.element.contains(e.relatedTarget)) mark(null) })
    this.element.addEventListener("drop", (e) => {
      const found = target(e)
      mark(null)
      if (!found) return
      e.preventDefault()
      this.dropField(found, this.editor.fieldOf(e), e.clientX, e.clientY)
    })

    // Not on each change of the selection, which would end one that a person makes with the mouse. An input method in Safari
    // writes before its keydown.
    for (const type of [ "keydown", "keyup", "pointerup" ]) this.element.addEventListener(type, stayInText, { capture: true })

    // A pill and its field in Input light up together. Only a pointer that rests on a pill moves the
    // tree, so one passing over pills on its way to Input does not scroll the field it is heading for.
    let hovered = null
    let timer = 0
    this.element.addEventListener("pointerover", (e) => {
      const element = e.target.closest(".flow-pill[data-path], .flow-rule[data-path]")
      const path = element && element.dataset.path
      if (path === hovered) return
      hovered = path
      clearTimeout(timer)
      this.editor.unlink()
      if (path) timer = setTimeout(() => this.editor.linkFromFlow(path), 150)
    })
    this.element.addEventListener("pointerleave", () => { hovered = null; clearTimeout(timer); this.editor.unlink() })
  }

  dropField(found, path, x, y) {
    if (found.kind === "rules") return this.addRule(found.element.rulesOwner, path)
    if (found.kind === "case") {
      const rule = this.ruleFor(path)
      return this.addCase(found.element.route, [ rule ], rule.right !== undefined ? rule.right : shortPath(path))
    }
    const row = found.element
    const ctx = row.ctx
    let relative = path
    if (ctx.item) {
      const n = norm(path)
      const base = `${ctx.listPath}.*`
      if (n === base) relative = ""
      else if (n.startsWith(base + ".")) relative = Core.segments(path).slice(Core.segments(base).length).join(".")
      else return this.editor.notice(`Inside "For each", use the fields of each item, under ${shortPath(ctx.listPath)}.`)
    }
    const value = { path: relative, fns: [] }
    const at = this.insertAt(row.dataset.row, { t: "value", value }, gapAt(row, x, y))
    // A list in a text is rarely wanted as it is: offer Count and For each at once.
    const input = this.editor.selectedEvent()
    const entry = at && input && Array.isArray(this.valueFor(value, ctx.scope(input))) && this.reg.pills.find((p) => p.ctx.parts === at.parts && p.ctx.index === at.index)
    if (entry) this.openPillMenu(entry.element, entry.value, entry.ctx)
  }

  // Pills and rules on a field of the tree, or under it.
  link(path) {
    const n = norm(path)
    for (const element of this.element.querySelectorAll("[data-path]")) {
      const p = element.dataset.path
      if (p && (p === n || p.startsWith(n + "."))) element.classList.add("is-linked")
    }
  }

  markPath(path) {
    for (const element of this.element.querySelectorAll("[data-path]")) if (element.dataset.path === path) element.classList.add("is-linked")
  }
}

const ownerKey = (owner) => (!owner ? "top" : owner.otherwise ? `${owner.otherwise.id}:otherwise` : owner.id)
const twoLines = (name, what) => h("span", null, h("strong", { text: name }), h("br"), h("span", { class: "note", text: what }))
const takesValues = ({ op }) => op === "is" || op === "is one of"
const valuePart = (path) => ({ t: "value", value: { path, fns: [] } })

// A part of the flow keeps its key in every drawing of the pane, so a menu finds its opener again.
const menuKeys = new WeakMap()
let lastKey = 0
const menuKey = (part) => menuKeys.get(part) || menuKeys.set(part, `menu-${++lastKey}`).get(part)

// The key code of a key that an input method took. What it does comes as input, and in Chrome the key itself comes again.
const INPUT_METHOD = 229

const isMac = /Mac|iP/.test(navigator.platform)

// With another script than Latin, the key goes by its place.
const isCommand = (e, letter) => (isMac ? e.metaKey : e.ctrlKey) && !e.altKey && !e.shiftKey && (e.key.toLowerCase() === letter || (e.key.charCodeAt(0) > 127 && e.code === `Key${letter.toUpperCase()}`))

function caretOffset(element) {
  const selection = getSelection()
  if (!selection.rangeCount || !element.contains(selection.getRangeAt(0).endContainer)) return -1
  return textBefore(element, selection.getRangeAt(0).endContainer, selection.getRangeAt(0).endOffset)
}

function textBefore(element, node, offset) {
  const range = document.createRange()
  range.selectNodeContents(element)
  range.setEnd(node, offset)
  return range.toString().length
}

// After an Enter, a text can be in several nodes.
function placeCaret(element, offset, options) {
  element.focus(options)
  let node = element.firstChild
  let at = Math.max(offset, 0)
  for (; at > node.length; node = node.nextSibling) at -= node.length
  getSelection().collapse(...(node.nodeType === Node.TEXT_NODE ? [ node, at ] : endOf(element)))
}

// The margin above and below a pill belongs to the row. A press there goes to the text at the nearer side of the pill.
function besidePill(row, x, y) {
  for (const pill of row.querySelectorAll(":scope > .flow-pill:not([hidden])")) {
    const { left, right, top, bottom } = pill.getBoundingClientRect()
    const margin = parseFloat(getComputedStyle(pill).marginBlockStart)
    if (x >= left && x <= right && y >= top - margin && y <= bottom + margin) return nearerSide(pill, x)
  }
}

// The text at that side, and the place in it next to the pill.
function nearerSide(pill, x) {
  const { left, right } = pill.getBoundingClientRect(), before = pill.previousElementSibling
  return x < (left + right) / 2 ? [ before, before.textContent.length ] : [ pill.nextElementSibling, 0 ]
}

// The last place in a text, in front of its <img>.
function endOf(element) {
  const text = element.lastChild.previousSibling
  return text ? [ text, text.length ] : [ element, 0 ]
}

// The caret and a selection can go past the <img> at the end of a text, where the next input would act on it, and in WebKit
// also past the end of a text that an undo made shorter. WebKit loses a caret on undo that setBaseAndExtent has set.
function stayInText() {
  const selection = getSelection()
  const { anchorNode, anchorOffset, focusNode, focusOffset } = selection
  const inText = (node, offset) => node instanceof Element && node.matches(".flow-gap") && offset >= node.childNodes.length - 1 ? endOf(node) : [ node, Math.min(offset, node?.length ?? offset) ]
  const [ start, from ] = inText(anchorNode, anchorOffset)
  const [ end, to ] = inText(focusNode, focusOffset)
  if (start === anchorNode && from === anchorOffset && end === focusNode && to === focusOffset) return
  if (start === end && from === to) selection.collapse(end, to)
  else selection.setBaseAndExtent(start, from, end, to)
}

// The gap and the offset under the pointer in a text.
function gapAt(row, x, y) {
  const position = document.caretPositionFromPoint ? document.caretPositionFromPoint(x, y) : null
  const range = !position && document.caretRangeFromPoint ? document.caretRangeFromPoint(x, y) : null
  const node = position ? position.offsetNode : range && range.startContainer
  const offset = position ? position.offset : range && range.startOffset
  const host = node && (node.nodeType === Node.TEXT_NODE ? node.parentElement : node)
  const gap = host && host.closest && host.closest(".flow-gap")
  if (gap && gap.parentElement === row) return { i: Number(gap.dataset.i), offset: textBefore(gap, node, offset) }
  const part = host && host.closest && host.closest(".flow-pill, .flow-each")
  if (part && part.parentElement === row) {
    const [ text, at ] = part.matches(".flow-pill") ? nearerSide(part, x) : [ part.nextElementSibling, 0 ]
    return { i: Number(text.dataset.i), offset: at }
  }
  return null
}

// The Transform pane: the flow as a column of steps joined by a line, each step with what it does to
// the selected event. On webhook, then Filter ("Only continue if"), Route with its cases and
// "Everything else", and Send.
import "transform/core"
import { h, icon, button, iconButton, keepFocus } from "editor/dom"
import { normText, shownFields, forSteps, nextId, isEnd, kindOf, isDate, norm, shortPath, show, fieldsOf, readableKey } from "editor/model"
import { menuHead, menuGroup, menuRow } from "editor/menus"

const { PostieCore: Core } = globalThis
const ROOTS = [ "body", "headers", "event", "source" ]
const FN_SHORT = { first: (f) => `first ${f.n}`, after: () => "text after", before: () => "text before", replace: () => "replace", upper: () => "upper", lower: () => "lower", count: () => "count", fallback: () => "if empty", date: () => "date" }
const SEPARATORS = [ [ "\n", "new line" ], [ ", ", "comma" ], [ " ", "space" ], [ "", "nothing" ] ]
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
    keepFocus(() => this.element.querySelectorAll("button, select"), () => this.draw(), { preventScroll: true })
    if (caret) this.focusGap(caret.row, caret.i, caret.offset, { preventScroll: true })
  }

  draw() {
    const { state } = this
    this.reg = { pills: [], rules: [], steps: {}, branches: [], links: [], counts: [], eachCounts: [], samples: [] }
    this.body = h("div", { class: "editor-scroll flow", tabindex: "0", role: "region", "aria-label": "Flow" },
      h("div", { class: "flow-node flow-webhook" },
        h("div", { class: "flow-head" },
          h("span", { class: "flow-icon" }, icon("sources")),
          h("h3", { class: "flow-title", text: state.hookUrl === null ? "On new item" : "On webhook" }),
          h("span", { class: "flow-note", text: `${state.sourceName} · every event starts here` }),
          h("span", { class: "flow-spacer" }),
          h("span", { class: "flow-count", text: state.loading ? "" : `${state.events.length} event${state.events.length === 1 ? "" : "s"}` }))),
      ...this.steps(this.flow.steps, null),
      this.editor.thread.element, this.editor.history.element)
    this.element.replaceChildren(
      this.editor.transformHeader(
        h("span", { class: "editor-pane-note", id: "pills-show", text: "Pills show" }),
        h("div", { class: "editor-segmented", role: "group", "aria-labelledby": "pills-show" },
          [ [ "values", "Values" ], [ "paths", "Fields" ] ].map(([ mode, label ]) => button(label, { "aria-pressed": String(state.pills === mode), onclick: () => { state.pills = mode; this.editor.hold(() => this.render()) } })))),
      this.body)
    this.paint()
    this.editor.popover.follow(this.element)
  }

  // What a person adds can end up below the edge of the pane. An open menu stays at its opener instead.
  reveal(element) {
    if (!this.editor.popover.isOpen) element.scrollIntoView({ block: "nearest" })
  }

  // The nodes of one list of steps, joined by flow lines with a + to insert a step.
  steps(list, owner) {
    const out = []
    list.forEach((step, i) => {
      out.push(this.line(list, i, owner, step.id), this.node(step, list), h("div", { class: "flow-end", "data-end": step.id }))
    })
    if (!list.some(isEnd)) {
      const key = ownerKey(owner)
      out.push(this.line(list, list.length, owner, "end:" + key))
      if (owner) out.push(h("div", { class: "flow-skip", "data-skip": key }, h("span", { class: "flow-skip-tag", text: "Skip" })))
      out.push(h("div", { class: "flow-end", "data-end": "end:" + key }))
    }
    return out
  }

  line(list, index, owner, next) {
    const add = iconButton("plus", "Add a step here", { class: "flow-add", onclick: (e) => this.openAddMenu(e.currentTarget, list, index, owner) })
    const element = h("div", { class: "flow-line", "data-next": next }, add)
    this.reg.links.push({ element, next })
    return element
  }

  node(step, list) {
    const remove = iconButton("close", "Delete this step", { onclick: () => this.deleteStep(step, list) })
    let element
    if (step.type === "filter") {
      element = h("div", { class: "flow-node flow-filter", "data-step": step.id, "data-drop": "rules" },
        h("div", { class: "flow-head" },
          h("span", { class: "flow-icon" }, icon("filter")),
          h("h3", { class: "flow-title", text: "Only continue if" }),
          this.matchSelect(step), this.headTools(this.count(step.id, "filter"), this.addRuleButton(step), remove)),
        step.rules.length ? this.rules(step) : h("p", { class: "flow-hint", text: "No rules yet, so every event continues. Add a rule, or drop a field from Input here." }))
      element.rulesOwner = step
    } else if (step.type === "send") {
      const sample = h("span", { class: "flow-note" })
      this.reg.samples.push({ element: sample, step: step.id })
      const title = [ h("span", { class: "flow-icon" }, icon("destinations")), h("span", { class: "flow-send-label" }, h("h3", { class: "flow-title", text: `Send to ${this.destination.title}` }), sample) ]
      const fields = shownFields(this.destination)
      element = h("div", { class: `flow-node flow-send${fields.some(({ label }) => label?.length > 8) ? " flow-send-wide" : ""}`, "data-step": step.id },
        fields.length === 1 ? h("div", { class: "flow-send-row" }, title, this.sendField(step, fields[0], this.destination.words.part, remove))
          : [ h("div", { class: "flow-head" }, title, this.headTools(remove)), ...fields.map((field) => h("div", { class: "flow-send-row" }, h("span", { class: "flow-field-label", text: field.label }), this.sendField(step, field, field.label.toLowerCase()))) ])
    } else {
      element = h("div", { class: "flow-node flow-route", "data-step": step.id, "data-drop": "case" },
        h("div", { class: "flow-head" },
          h("span", { class: "flow-icon" }, icon("route")),
          h("h3", { class: "flow-title", text: "Route" }),
          h("span", { class: "flow-note", text: "the first case that matches runs" }),
          this.headTools(button("+ Case", { "data-menu": menuKey(step), onclick: (e) => this.openCaseMenu(e.currentTarget, step) }), remove)))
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
    return [
      this.textRow(step.fields[name], { key, step: step.id, scope: (e) => e, path: "", hint, label }),
      h("span", { class: "flow-tools" },
        iconButton("plus", `Add a field to the ${part}`, { onmousedown: (e) => e.preventDefault(), onclick: (e) => this.openFieldPicker(e.currentTarget, { title: `Add a field to the ${part}`, step: step.id, pick: (path) => this.insertAt(key, valuePart(path), this.lastGapIn(key)) }) }),
        name === this.destination.main && Object.keys(this.destination.tokens).length > 0 && this.mentionButton(step), ...tools)
    ]
  }

  count(id, kind) {
    const element = h("span", { class: "flow-count" })
    this.reg.counts.push({ element, id, kind })
    return element
  }

  matchSelect(owner) {
    if (owner.rules.length < 2) return null
    return h("select", { class: "flow-select", "aria-label": "Match", onchange: (e) => { owner.match = e.target.value; this.editor.changed() } },
      [ [ "all", "all of" ], [ "any", "any of" ] ].map(([ value, label ]) => h("option", { value, selected: owner.match === value, text: label })))
  }

  // The count and buttons at the end of a header wrap together, so a narrow pane keeps them in one row.
  headTools(...children) {
    return h("span", { class: "flow-tools flow-head-tools" }, children)
  }

  addRuleButton(owner) {
    return button("+ Rule", { title: "Add a rule. You can also drop a field from Input here.", onclick: (e) => this.openFieldPicker(e.currentTarget, { title: "Add a rule on…", pick: (path) => this.addRule(owner, path) }) })
  }

  caseBranch(route, c, k) {
    const remove = iconButton("close", "Delete this case", { onclick: () => { route.cases.splice(route.cases.indexOf(c), 1); this.editor.changed({ rerender: true }) } })
    const label = h("input", { class: "flow-case-name", type: "text", value: c.label || "", placeholder: `Case ${k + 1}`, "aria-label": "Case name", spellcheck: "false",
      oninput: (e) => { c.label = e.target.value; this.editor.save() } })
    const box = h("div", { class: "flow-node flow-case", "data-step": c.id, "data-drop": "rules" },
      h("div", { class: "flow-head" }, h("span", { class: "flow-tag", text: k ? "Else if" : "If" }), label, this.matchSelect(c), this.headTools(this.count(c.id, "case"), this.addRuleButton(c), remove)),
      c.rules.length ? this.rules(c) : h("p", { class: "flow-hint", text: "No rules yet, so this case takes no event. Add a rule, or drop a field from Input here." }))
    box.rulesOwner = c
    const element = h("div", { class: "flow-branch", "data-branch": c.id }, box, h("div", { class: "flow-branch-steps" }, this.steps(c.steps, c)))
    this.reg.steps[c.id] = box
    this.reg.branches.push({ element, route, index: k })
    return element
  }

  otherwiseBranch(route) {
    const element = h("div", { class: "flow-branch flow-otherwise", "data-branch": `${route.id}:otherwise` },
      h("div", { class: "flow-node flow-case", "data-step": `${route.id}:otherwise` },
        h("div", { class: "flow-head" }, h("span", { class: "flow-tag", text: "Else" }), h("h4", { class: "flow-title", text: "Everything else" }), h("span", { class: "flow-spacer" }), this.count(`${route.id}:otherwise`, "case"))),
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
    const mark = h("span", { class: "flow-mark" })
    const left = h("span", { class: "flow-left" })
    const leftLabel = h("span", { class: "flow-left-label", text: "this event:" })
    const element = h("li", { class: "flow-rule", "data-rule": menuKey(rule), "data-path": norm(rule.value.path) },
      mark,
      h("span", { class: "flow-rule-check" },
        this.pill(rule.value, { where: "rule", scope: (e) => e, path: norm(rule.value.path) }),
        h("select", { class: "flow-select", "aria-label": "Check", onchange: (e) => this.setOp(rule, e.target.value) }, ops.map((op) => h("option", { value: op, selected: op === rule.op, text: op }))),
        unary ? null : h("input", { class: "flow-right", type: "text", value: Array.isArray(rule.right) ? rule.right.join(", ") : rule.right ?? "", "aria-label": "Value", spellcheck: "false", list: listId,
          placeholder: rule.op === "is one of" ? "a, b, c" : "value",
          oninput: (e) => { rule.right = rule.op === "is one of" ? e.target.value.split(",").map((s) => s.trim()) : e.target.value; this.editor.changed() } }),
        unary ? null : h("datalist", { id: listId }, this.seenValues(rule.value).map((value) => h("option", { value })))),
      h("span", { class: "flow-left-box" }, leftLabel, left),
      iconButton("close", "Delete this rule", { onclick: () => { owner.rules.splice(owner.rules.indexOf(rule), 1); this.editor.changed({ rerender: true }) } }))
    this.reg.rules.push({ key, mark, left, leftLabel })
    return element
  }

  setOp(rule, op) {
    const was = rule.right
    rule.op = op
    if (Core.OPS[op].unary) delete rule.right
    else if (op === "is one of" && !Array.isArray(was)) rule.right = was == null || was === "" ? [] : [ String(was) ]
    else if (op !== "is one of" && Array.isArray(was)) rule.right = was.join(", ")
    else if (was === undefined) rule.right = ""
    this.editor.changed({ rerender: true })
  }

  seenValues(value) {
    const out = []
    for (const input of this.state.events) {
      const v = this.valueFor(value, input, input)
      if (v == null || typeof v === "object") continue
      if (!out.includes(String(v))) out.push(String(v))
      if (out.length >= 12) break
    }
    return out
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
    owner.rules.push(this.ruleFor(path))
    this.editor.changed({ rerender: true })
    this.reveal(this.reg.steps[owner.id].querySelector(".flow-rule:last-child"))
  }

  // ---------- values ----------

  valueFor(value, scope, input = this.editor.selectedEvent()) {
    try { return Core.value(value, scope, this.editor.edgeFor(input), input) } catch { return undefined }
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
    const row = h("div", { class: "flow-text", "data-row": ctx.key, "data-drop": "text" })
    row.parts = parts
    row.ctx = ctx
    parts.forEach((part, i) => {
      if (part.t === "text") row.append(this.gap(parts, i, ctx))
      else if (part.t === "value") row.append(this.pill(part.value, { ...ctx, where: ctx.item ? "item" : "text", path: ctx.item ? ctx.path + (part.value.path ? "." + norm(part.value.path) : "") : norm(part.value.path), parts, index: i }))
      else if (part.t === "token") row.append(this.token(parts, i, ctx))
      else if (part.t === "each") row.append(this.each(parts, i, ctx))
    })
    // An empty text shows a hint, also once the user clears it.
    const hint = ctx.item ? "Drag a field of each item here, or use + Item field" : ctx.hint || "Write the message, or drag a field here."
    const showHint = () => {
      if (parts.every((part) => part.t === "text" && part.text === "")) row.dataset.empty = hint
      else delete row.dataset.empty
    }
    showHint()
    row.addEventListener("input", showHint)
    row.addEventListener("pointerdown", (e) => {
      row.removeAttribute("data-all")
      if (e.target !== row) return
      e.preventDefault()
      const gaps = row.querySelectorAll(":scope > .flow-gap:not([hidden])")
      const last = gaps[gaps.length - 1]
      if (!placeCaretBeside(row, e.clientX, e.clientY) && last) placeCaret(last, last.textContent.length)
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
    const name = parts[i].token
    const info = this.destination.tokens[name]
    return h("button", { type: "button", class: "flow-pill flow-token", title: info.hint, onmousedown: (e) => e.preventDefault(),
      onclick: (e) => this.editor.popover.open(e.currentTarget, info.label, () => [
        menuHead(info.label, info.hint),
        menuRow({ onclick: () => { this.editor.popover.close(); this.removePart(parts, i, ctx.key) } }, "Remove")
      ]) }, info.label)
  }

  mentionButton(step) {
    const names = Object.keys(this.destination.tokens)
    const row = `${step.id}.${this.destination.main}`
    return button("@", { "aria-label": "Insert a mention", title: "Insert a mention", variant: "ghost", class: "flow-mention", onmousedown: (e) => e.preventDefault(), onclick: (e) => {
      const at = this.lastGapIn(row)
      this.editor.popover.open(e.currentTarget, "Insert a mention", () => [
        menuHead("Insert a mention"),
        ...names.map((name) => menuRow({ class: "editor-menu-row-two", "data-token": name, onclick: () => { this.editor.popover.close(); this.insertAt(row, { t: "token", token: name }, at) } },
          h("strong", { text: this.destination.tokens[name].label }), h("span", { class: "editor-muted", text: this.destination.tokens[name].hint })))
      ])
    } })
  }

  each(parts, i, ctx) {
    const part = parts[i]
    const listPath = ctx.item ? ctx.path + (part.list.path ? "." + norm(part.list.path) : "") : norm(part.list.path)
    const key = `${ctx.key}.${i}`
    const firstItem = (e) => Core.list(this.valueFor(part.list, ctx.scope(e), e))[0]
    const n = h("span", { class: "flow-count" })
    this.reg.eachCounts.push({ element: n, list: part.list, scope: ctx.scope, step: ctx.step })
    return h("div", { class: "flow-each", "data-each": key },
      h("div", { class: "flow-each-head" },
        h("span", { class: "flow-each-title", text: "For each" }),
        this.pill(part.list, { ...ctx, where: "list", path: listPath, parts, index: i }), n,
        h("span", { class: "editor-muted", text: "one line, joined by" }),
        h("select", { class: "flow-select", "aria-label": "Between lines", onchange: (e) => { part.sep = e.target.value; this.editor.changed() } },
          SEPARATORS.map(([ value, label ]) => h("option", { value, selected: part.sep === value, text: label }))),
        h("span", { class: "flow-spacer" }),
        button("+ Item field", { onclick: (e) => this.openFieldPicker(e.currentTarget, { title: "Add a field of each item", item: firstItem, step: ctx.step, pick: (path) => this.insertAt(key, valuePart(path), this.lastGapIn(key)) }) }),
        iconButton("close", "Stop repeating", { onclick: () => this.removePart(parts, i, ctx.key) })),
      this.textRow(part.parts, { key, step: ctx.step, scope: firstItem, item: true, path: listPath + ".*", listPath }))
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
    parts.splice(i, 1, { t: "text", text: text.slice(0, offset) }, part, { t: "text", text: text.slice(offset) })
    this.editor.changed({ rerender: true })
    this.focusGap(row, i + 2, 0)
    return { parts, index: i + 1 }
  }

  // ---------- adding and deleting steps ----------

  make(type, rest) {
    const id = nextId(this.flow, "s")
    if (type === "filter") return { id, type, match: "all", rules: [] }
    if (type === "send") return { id, type, fields: Object.fromEntries(shownFields(this.destination).map(({ name }) => [ name, normText([]) ])) }
    return { id, type, cases: [], otherwise: rest }
  }

  // The + that the person pressed stays above the new step, and keeps the focus.
  addStep(type, list, index, line) {
    const step = this.make(type, [])
    line.dataset.next = step.id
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

  caseName(id) {
    let name = "this case"
    forSteps(this.flow, (step) => { if (step.type === "route") step.cases.forEach((c, k) => { if (c.id === id) name = c.label || `Case ${k + 1}` }) })
    return name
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
    // The case that took the event is on the path, the cases above it were checked and passed by.
    for (const branch of this.reg.branches) {
      const taken = trace.cases[branch.route.id]
      const at = taken === undefined ? -1 : taken === "otherwise" ? branch.route.cases.length : branch.route.cases.findIndex((c) => c.id === taken)
      branch.element.classList.toggle("is-taken", at === branch.index)
      branch.element.classList.toggle("is-passed", at > branch.index)
    }
    for (const c of this.reg.counts) {
      let n
      if (c.kind === "filter") n = all.filter((r) => r && r.trace && r.trace.steps[c.id] && r.trace.steps[c.id].passed).length
      else {
        const [ routeId, other ] = c.id.split(":")
        n = all.filter((r) => r && r.trace && (other ? r.trace.cases[routeId] === "otherwise" : Object.values(r.trace.cases).includes(c.id))).length
      }
      c.element.textContent = state.loading || !all.length ? "" : c.kind === "filter" ? `${n} of ${all.length} pass` : `${n} of ${all.length}`
      c.element.title = c.kind === "filter" ? `${n} of the ${all.length} recent events pass this filter` : `${n} of the ${all.length} recent events take this case`
    }
    for (const rule of this.reg.rules) {
      const live = trace.rules[rule.key]
      const seen = live || preview.rules[rule.key]
      const shown = seen ? show(seen.left, this.destination, 24) : null
      const [ name, label, kind ] = live ? (live.ok ? [ "check", "Matches this event", "ok" ] : [ "close", "Does not match this event", "no" ]) : [ null, "Not checked for this event: the run did not get here", "unchecked" ]
      rule.mark.className = `flow-mark flow-mark-${kind}`
      rule.mark.title = label
      rule.mark.replaceChildren(name ? icon(name, label) : h("span", { class: "flow-dot", role: "img", "aria-label": label }))
      rule.left.textContent = shown ? shown.text : ""
      rule.leftLabel.hidden = !shown
      rule.left.className = `flow-left ${shown ? `flow-kind-${shown.kind}` : ""}`
      rule.left.title = shown ? `This event: ${shown.title}` : ""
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
        pill.element.replaceChildren(...[ h("span", { class: "flow-pill-text", text: label.name }), label.fns && h("span", { class: "flow-pill-fns", text: label.fns }) ].filter(Boolean))
      } else {
        const shown = show(value, this.destination, 40)
        pill.element.className = `flow-pill flow-kind-${shown.kind}`
        pill.element.replaceChildren(...[ h("span", { class: "flow-pill-text", text: shown.text }), label.fns && h("span", { class: "flow-pill-fx", title: label.fns, text: "ƒ" }) ].filter(Boolean))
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

  // The flow line on the path of the event, and where its run ended.
  paintEnd(result, trace) {
    const stop = trace.stop
    const reached = (id) => !!(trace.steps[id] && trace.steps[id].reached)
    for (const link of this.reg.links) {
      let on
      if (!link.next.startsWith("end:")) on = reached(link.next)
      else if (!stop || result.status !== "skip") on = false
      else on = stop.at === "end" ? link.next === "end:top" : stop.at === "case" ? link.next === `end:${stop.step}` : stop.at === "otherwise" ? link.next === `end:${stop.step}:otherwise` : false
      link.element.classList.toggle("is-on", on)
    }
    for (const element of this.body.querySelectorAll(".flow-chip")) element.remove()
    for (const element of this.body.querySelectorAll(".flow-skip")) {
      element.classList.remove("is-hit")
      element.firstChild.textContent = "Skip"
    }
    if (!result || !stop) return
    let slot = null
    let chip = null
    if (result.status === "send") {
      slot = stop.step
      chip = h("span", { class: "badge tone-success flow-chip" }, icon("check"), "Sent")
    } else if (result.status === "error") {
      slot = stop.step
      chip = h("span", { class: "badge tone-danger flow-chip" }, icon("alert"), `Error: ${result.message}`)
    } else if (stop.at === "filter") {
      slot = stop.step
      chip = h("span", { class: "badge tone-neutral flow-chip" }, icon("minus_circle"), "Skipped at Only continue if")
    } else {
      const key = stop.at === "end" ? "top" : stop.at === "otherwise" ? `${stop.step}:otherwise` : stop.step
      const where = stop.at === "end" ? "the end: no Send" : stop.at === "otherwise" ? "Everything else" : `${this.caseName(stop.step)}: no Send`
      const skip = this.body.querySelector(`[data-skip="${CSS.escape(key)}"]`)
      if (skip) {
        skip.classList.add("is-hit")
        skip.firstChild.textContent = `Skipped at ${where}`
        return
      }
      slot = `end:${key}`
      chip = h("span", { class: "badge tone-neutral flow-chip" }, icon("minus_circle"), `Skipped at ${where}`)
    }
    const host = slot && this.body.querySelector(`[data-end="${CSS.escape(slot)}"]`)
    if (host) host.append(chip)
    else this.body.append(h("div", { class: "flow-end" }, chip))
  }

  // ---------- menus ----------

  // "+" on a flow line: a Filter, a Route or a Send, where each can go.
  openAddMenu(anchor, list, index, owner) {
    const endsAfter = list.slice(index).some(isEnd)
    const options = [ [ "filter", "Only continue if", "Skip the events that do not match its rules." ] ]
    if (owner === null && !list.some((step) => step.type === "route")) options.push([ "route", "Route", endsAfter ? "Different messages for different events. The steps below move to Everything else." : "Different messages for different events." ])
    if (!endsAfter) options.push([ "send", `Send to ${this.destination.title}`, this.destination.words.send ])
    this.editor.popover.open(anchor, "Add a step", () => [
      menuHead("Add a step"),
      ...options.map(([ type, title, hint ]) => menuRow({ class: "editor-menu-row-two", "data-add": type, onclick: () => { this.editor.popover.close(); this.addStep(type, list, index, anchor.parentElement) } },
        h("strong", { text: title }), h("span", { class: "editor-muted", text: hint })))
    ], { focus: anchor.matches(":focus-visible") })
  }

  // "+ Case": the values of a field in the recent events, with how many events have each.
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
    for (const input of this.state.events) { walk(input.body, "body", 1); walk(input.headers, "headers", 1) }
    const others = Object.keys(distinct).filter((path) => !hinted.includes(path) && distinct[path].size > 1 && distinct[path].size <= 12)
      .sort((a, b) => distinct[a].size - distinct[b].size || a.localeCompare(b))
    return { hints: hinted.filter((path) => distinct[path] && distinct[path].size > 1), others }
  }

  openCaseMenu(anchor, route) {
    const fields = this.caseFields()
    if (this.caseField === undefined || ![ ...fields.hints, ...fields.others ].includes(this.caseField)) this.caseField = fields.hints[0] || ""
    const source = this.editor.sourceOf()
    this.editor.popover.open(anchor, "Add a case", () => {
      const path = this.caseField
      const select = h("select", { class: "flow-select", "aria-label": "Field", onchange: (e) => { this.caseField = e.target.value; this.editor.popover.refresh() } },
        h("option", { value: "", selected: !path, text: "Pick a field…" }),
        fields.hints.length ? h("optgroup", { label: `Suggested for ${source.title}` }, fields.hints.map((p) => h("option", { value: p, selected: p === path, text: shortPath(p) }))) : null,
        fields.others.length ? h("optgroup", { label: "Fields that vary in your events" }, fields.others.map((p) => h("option", { value: p, selected: p === path, text: shortPath(p) }))) : null)
      const rows = []
      if (path) {
        const groups = new Map()
        for (const input of this.state.events) {
          const v = Core.read(input, path)
          if (v === undefined || (v && typeof v === "object")) continue
          const key = Core.text(v)
          groups.set(key, (groups.get(key) || 0) + 1)
        }
        const taken = new Set(route.cases.filter((c) => c.rules.length && c.rules[0].op === "is" && c.rules[0].value.path === path).map((c) => c.rules[0].right))
        for (const [ value, n ] of [ ...groups ].sort((a, b) => b[1] - a[1])) {
          const added = taken.has(value)
          rows.push(menuRow({ class: "editor-menu-row-split", disabled: added, "data-value": value, onclick: () => { this.addCase(route, [ { value: { path, fns: [] }, op: "is", right: value } ], value); this.editor.popover.refresh() } },
            h("span", null, h("span", { class: "flow-pill-static", text: shortPath(path) }), " is ", h("strong", { text: value || '""' })),
            h("span", { class: "editor-muted", text: added ? "added" : `${n} event${n === 1 ? "" : "s"}` })))
        }
      }
      if (!rows.length) rows.push(h("p", { class: "editor-menu-empty", text: path ? "No event has a value here." : this.state.events.length ? "Pick a field to see the values your recent events have." : "Cases are suggested from the recent events. This source has none yet." }))
      return [
        menuHead("Add a case", "From your recent events"),
        h("label", { class: "editor-menu-field" }, "Values of ", select),
        h("div", { class: "editor-menu-list" }, rows),
        h("hr", { class: "editor-menu-sep" }),
        menuRow({ onclick: () => { this.editor.popover.close(); this.addCase(route, [], "").querySelector("button").focus() } }, "Empty case: write its rules")
      ]
    }, { focus: anchor.matches(":focus-visible") })
  }

  // A searchable list of fields with their values, for "+ Rule", "+ Field" and "+ Item field".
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
      const search = h("input", { class: "flow-search", type: "search", placeholder: "Search fields", value: query, "aria-label": "Search fields",
        oninput: (e) => {
          query = e.target.value
          const at = e.target.selectionStart
          this.editor.popover.refresh()
          this.editor.popover.element.querySelector(".flow-search").setSelectionRange(at, at)
        } })
      return [
        menuHead(options.title),
        search,
        h("div", { class: "editor-menu-list" },
          rows.slice(0, 120).map((row) => {
            const shown = show(row.value, this.destination, 28)
            return menuRow({ class: "editor-menu-row-split", "data-field": row.path, onclick: () => { this.editor.popover.close(); options.pick(row.path) } },
              h("span", { class: "editor-mono", text: options.item ? row.path || "the item itself" : shortPath(row.path) }), h("span", { class: `editor-muted flow-kind-${shown.kind}`, text: shown.text }))
          }),
          rows.length ? null : h("p", { class: "editor-menu-empty", text: input ? "No field matches." : "Fields come from the recent events. This source has none yet." }))
      ]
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
      const out = [ h("div", { class: "editor-menu-head" }, h("strong", { class: "editor-mono", text: (ctx.item ? "each item's " : "") + label.name }), h("span", { class: `flow-result flow-kind-${current.kind}`, text: current.text })) ]
      if (event() && event() !== this.editor.selectedEvent()) out.push(h("p", { class: "editor-menu-note", text: `Results for #${event().event.id}, the first event that reaches this Send.` }))
      if (value.fns.length) {
        out.push(menuGroup("Applied, in order"))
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
        offers.push({ group, row: menuRow({ class: "editor-menu-row-split", "data-fn": f.fn, onclick: () => change(() => value.fns.splice(at, 0, f)) }, h("span", { text: title }), h("span", { class: `flow-result flow-kind-${shown.kind}`, text: shown.text })) })
      }
      const type = info.type
      const sample = Core.text(base)
      if (type === "list") add("Count", { fn: "count" }, "Format")
      if (type === "text" || type === "number") add("First 7 characters", { fn: "first", n: 7 }, "Format")
      if (type === "text") {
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
        if (offer.group !== group) out.push(menuGroup(group = offer.group))
        out.push(offer.row)
      }
      if (ctx.where === "text" && type === "list") {
        out.push(menuGroup("List"))
        out.push(menuRow({ class: "editor-menu-row-split", "data-fn": "each", onclick: () => { this.editor.popover.close(); this.toEach(ctx) } },
          h("span", { text: "For each item, one line" }), h("span", { class: "flow-result flow-kind-list", text: `${Core.list(result(value.fns)).length} lines` })))
      }
      if (ctx.where === "text" || ctx.where === "item") out.push(h("hr", { class: "editor-menu-sep" }), menuRow({ onclick: () => { this.editor.popover.close(); this.removePart(ctx.parts, ctx.index, ctx.key) } }, "Remove this pill"))
      return out
    }, { focus: anchor.matches(":focus-visible") })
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
    const input = (key, label, type = "text") => h("input", { class: "flow-arg", type, value: f[key] ?? "", "aria-label": label, spellcheck: "false", min: type === "number" ? "1" : null, oninput: set(key) })
    let args
    if (f.fn === "first") args = h("span", { class: "flow-args" }, "First ", input("n", "Characters", "number"), " characters")
    else if (f.fn === "after" || f.fn === "before") args = h("span", { class: "flow-args" }, f.fn === "after" ? "Text after " : "Text before ", input("find", "Text to find"))
    else if (f.fn === "replace") args = h("span", { class: "flow-args" }, "Replace ", input("find", "Text to find"), " with ", input("with", "Replacement"))
    else if (f.fn === "fallback") args = h("span", { class: "flow-args" }, "If empty, use ", input("value", "Text if empty"))
    else if (f.fn === "date") {
      args = h("select", { class: "flow-select", "aria-label": "Date style", onchange: (e) => change(() => { f.style = e.target.value }) },
        STYLES.map(([ style, title ]) => h("option", { value: style, selected: f.style === style, text: title })))
    } else if (f.fn === "link") {
      const urls = this.urlCandidates(value.path, ctx)
      if (!urls.includes(f.url.path)) urls.push(f.url.path)
      args = h("span", { class: "flow-args" }, "Link to ",
        h("select", { class: "flow-select", "aria-label": "URL", onchange: (e) => change(() => { f.url = { path: e.target.value, fns: [] } }) },
          urls.map((path) => h("option", { value: path, selected: path === f.url.path, text: path === "" ? "the item" : /^(body|headers)\./.test(path) ? shortPath(path) : path }))),
        " shown as ", h("input", { class: "flow-arg", type: "text", value: f.text ?? "", placeholder: "the value", "aria-label": "Link text", spellcheck: "false",
          oninput: (e) => { if (e.target.value) f.text = e.target.value; else delete f.text; this.editor.changed() } }))
    } else args = h("span", { class: "flow-args", text: def && def.label ? def.label(f) : def ? def.title : f.fn })
    return h("div", { class: "editor-menu-applied", "data-applied": f.fn }, args, iconButton("close", "Remove this format", { onclick: () => change(() => value.fns.splice(j, 1)) }))
  }

  // URL fields near a pill: its siblings first, then the rest, html_url before url.
  urlCandidates(path, ctx) {
    const event = this.sampleEvent(ctx) || this.editor.selectedEvent()
    if (!event) return []
    const root = ctx.item ? ctx.scope(event) : event
    const all = fieldsOf(root).filter((row) => typeof row.value === "string" && /^https?:\/\//.test(row.value)).map((row) => row.path)
    const parent = Core.segments(path).slice(0, -1).join(".")
    const rank = (p) => (Core.segments(p).slice(0, -1).join(".") === parent ? 0 : 2) + (/html_url$/.test(p) ? 0 : /(^|\.)url$/.test(p) ? 0.5 : 1)
    return all.sort((a, b) => rank(a) - rank(b) || a.length - b.length)
  }

  // A list pill becomes "For each item, one line" on a line of its own.
  toEach(ctx) {
    const { parts, index: i } = ctx
    parts[i] = { t: "each", list: parts[i].value, sep: "\n", parts: [ { t: "text", text: "" } ] }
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
function placeCaretBeside(row, x, y) {
  for (const pill of row.querySelectorAll(":scope > .flow-pill:not([hidden])")) {
    const { left, right, top, bottom } = pill.getBoundingClientRect()
    const margin = parseFloat(getComputedStyle(pill).marginBlockStart)
    if (x < left || x > right || y < top - margin || y > bottom + margin) continue

    const isBefore = x < (left + right) / 2
    const gap = isBefore ? pill.previousElementSibling : pill.nextElementSibling
    placeCaret(gap, isBefore ? gap.textContent.length : 0)
    return true
  }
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
  const pill = host && host.closest && host.closest(".flow-pill, .flow-each")
  if (pill && pill.parentElement === row) {
    const next = [ ...row.children ].slice([ ...row.children ].indexOf(pill) + 1).find((element) => element.classList.contains("flow-gap"))
    if (next) return { i: Number(next.dataset.i), offset: 0 }
  }
  return null
}

import { Controller } from "@hotwired/stimulus"
import * as PillText from "pill_text"

// A text with pills that the browser edits, in a form, and the menu of the fields that a person can put into it.
export default class extends Controller {
  static targets = [ "text", "menu", "fields", "ready" ]
  static values = { name: String }

  initialize() {
    this.place = PillText.END
    this.places = new Map() // Where the caret was in each text that there has been, for an undo.
  }

  // Also when an answer has moved the text in which a person writes, and Chrome has forgotten their caret.
  textTargetConnected(text) {
    this.units = PillText.unitsOf(text)
    if (document.activeElement === text) PillText.goTo(text, this.place)
  }

  // A menu stays as it is while the page around it is drawn again. A page that comes with this mark would have the menu
  // taken out for a moment, which closes it. One about another event or another destination takes its place.
  menuTargetConnected(menu) {
    menu.toggleAttribute("data-turbo-permanent", true)
    this.dropOldMenus()
  }

  // One that is open goes when the person is done with it.
  dropOldMenus() {
    const old = this.menuTargets.filter((menu) => !this.hasButtonFor(menu) && !menu.matches(":popover-open"))
    old.forEach((menu) => menu.remove())
  }

  hasButtonFor(menu) {
    return Boolean(this.element.querySelector(`[popovertarget="${menu.id}"]`))
  }

  // A pill that postie made for what a person typed. It is for one time, also when an answer moves its menu.
  readyTargetConnected(currentTarget) {
    this.insert({ currentTarget })
    currentTarget.remove()
  }

  // A form takes the text along as it is at that moment.
  write({ formData }) {
    formData.set(this.nameValue, JSON.stringify(PillText.partsIn(this.textTarget)))
  }

  meetAnswer({ target: stream }) {
    const drawn = stream.templateElement.content.getElementById(this.textTarget.id)
    if (drawn) PillText.matchDrawn(this.textTarget, drawn)
  }

  // After an undo, a browser selects what came back, so the next letter would take its place. Safari can also leave the
  // caret where there is no letter.
  change({ inputType }) {
    const { textTarget: text } = this
    this.units = PillText.unitsOf(text)
    if (inputType?.startsWith("history")) {
      const { end } = this.places.get(this.wording) ?? PillText.placeIn(text) ?? this.place
      PillText.goTo(text, { start: end, end })
    }
    this.follow()
    text.classList.toggle("is-empty", this.units.length === 0)
  }

  // An undo also takes back what a person searched for in a menu that is closed now, and the caret goes there.
  stay({ target, inputType }) {
    if (inputType?.startsWith("history") && !target.checkVisibility()) PillText.goTo(this.textTarget, this.place)
  }

  // On a pill, a person goes on behind it. In the room below the words, they go on at their end.
  enter(event) {
    const { textTarget: text } = this
    const pill = PillText.pillAround(event.target)
    if (pill) this.place = PillText.placeBehind(text, pill)
    if (event.target !== text || event.shiftKey || event.clientY <= bottomOf(text)) return

    event.preventDefault()
    PillText.goTo(text, PillText.END)
  }

  // Where the person is, for the time that a menu has the caret, or that the browser loses it.
  follow() {
    const { textTarget: text } = this
    if (document.activeElement !== text) return

    const place = PillText.placeIn(text)
    const { isCollapsed, anchorNode } = getSelection()
    if (place) this.place = place
    if (!place || (isCollapsed && PillText.pillAround(anchorNode))) PillText.goTo(text, this.place)
    this.places.set(this.wording, this.place)
  }

  // A browser gives the focus back without the caret.
  arrive({ target }) {
    if (target === this.textTarget) PillText.goTo(target, this.place)
  }

  // Nobody can write on a pill, or over a part of one. A letter there is for the text behind it.
  leavePill({ target, key, metaKey, ctrlKey }) {
    this.follow()
    const { textTarget: text, place } = this
    const { anchorNode, focusNode } = getSelection()
    const pill = PillText.pillAround(target)
    const isLetter = key.length === 1 && key !== " " && !metaKey && !ctrlKey

    if (pill && isLetter) PillText.goTo(text, PillText.placeBehind(text, pill))
    else if (!pill && [ anchorNode, focusNode ].some(PillText.pillAround)) PillText.goTo(text, place)
  }

  // Words, line breaks and pills, whatever a person presses, pastes or drops. The browser only writes letters, since
  // Chrome and Safari do the rest each in a way of its own. Safari also asks about what `write` does, without data.
  keepPlain(event) {
    const { textTarget: text } = this
    const { inputType, data, dataTransfer } = event
    const [ range ] = event.getTargetRanges()
    const isBreak = [ "insertParagraph", "insertLineBreak" ].includes(inputType)
    const isEdit = inputType.startsWith("delete") || (inputType === "insertText" && data && !range.collapsed)
    if (event.isComposing || !event.cancelable) return

    if (inputType === "insertFromDrop") {
      event.preventDefault()
      PillText.insert(text, PillText.placeOf(text, range), plainFrom(dataTransfer))
    } else if (isBreak || isEdit) {
      event.preventDefault()
      const place = getSelection().isCollapsed ? PillText.placeOf(text, range) : PillText.placeIn(text)
      PillText.write(text, place, isBreak ? "<br>" : escaped(data ?? ""))
    } else if (inputType.startsWith("format")) {
      event.preventDefault()
    }
  }

  // An input method writes by itself, but Chrome writes none of its letters over a pill.
  beginComposing() {
    this.follow()
    const { start, end } = this.place
    this.composed = { start, next: this.units[end] }
    if (start < end) PillText.write(this.textTarget, { start, end }, "")
  }

  // Before a pill that begins the text, Safari breaks the line behind such letters, and Chrome puts the caret behind it
  // when a person takes them back.
  endComposing({ data }) {
    const { textTarget: text, composed: { start, next } } = this
    const end = start + data.length
    const isBroken = next !== "\n" && PillText.unitsOf(text)[end] === "\n"
    if (isBroken) PillText.write(text, { start: end, end: end + 1 }, "")
    else if (!data) PillText.goTo(text, { start: end, end })
  }

  // Of a pill that ends a line, a browser only takes the words along, and it would come back as them.
  copy(event) {
    const { textTarget: text } = this
    const place = PillText.placeIn(text)
    if (!place || place.start === place.end) return

    event.preventDefault()
    event.clipboardData.setData("text/html", PillText.htmlIn(text, place))
    event.clipboardData.setData("text/plain", getSelection().toString())
    if (event.type === "cut") PillText.write(text, place, "")
  }

  paste(event) {
    event.preventDefault()
    this.follow()
    PillText.insert(this.textTarget, this.place, plainFrom(event.clipboardData))
  }

  // The text gets the focus, and with it the caret, before the browser drops something into it.
  drop({ clientX, clientY }) {
    this.place = PillText.placeOf(this.textTarget, document.caretRangeFromPoint(clientX, clientY))
  }

  // A key right after it is for the menu, so it opens only once its fields are there.
  pickWithSlash(event) {
    const isLoaded = this.fieldsTarget.querySelector("input")
    if (event.key !== "/" || event.isComposing || !isLoaded) return

    this.follow()
    if (!PillText.takesSlash(this.textTarget, this.place)) return

    event.preventDefault()
    this.fieldsTarget.showPopover({ source: this.textTarget })
  }

  // A second one writes it.
  writeSlash(event) {
    if (event.key !== "/" || event.target.value) return

    event.preventDefault()
    event.target.closest("[popover]").hidePopover()
    PillText.write(this.textTarget, this.place, "/")
  }

  insert({ currentTarget }) {
    this.put(currentTarget, currentTarget.dataset.pill)
  }

  insertField({ currentTarget }) {
    this.put(currentTarget, PillText.pillOf(currentTarget).outerHTML)
  }

  put(row, html) {
    row.closest("[popover]").hidePopover()
    PillText.insertPill(this.textTarget, this.place, html)
  }

  // One letter for each unit, since a person can change what a pill stands for, and no undo knows of that.
  get wording() {
    return PillText.unitsOf(this.textTarget).map(([ first ]) => first).join("")
  }
}

function bottomOf(text) {
  const range = document.createRange()
  range.selectNodeContents(text)
  return range.getBoundingClientRect().bottom || text.getBoundingClientRect().top
}

function plainFrom(data) {
  const html = data.getData("text/html")
  return html.includes("flow-pill") ? PillText.cleaned(html) : escaped(data.getData("text/plain"))
}

function escaped(words) {
  const element = document.createElement("div")
  element.textContent = words
  return element.innerHTML.replace(/\r?\n/g, "<br>")
}

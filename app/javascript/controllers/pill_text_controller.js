import { Controller } from "@hotwired/stimulus"
import { caretAtEnd, cleaned, insertPill, partsIn, pillOf, select, takesSlash, writeAt } from "pill_text"

// A text with pills that the browser edits, in a form, and the menu of the fields that a person can put into it.
export default class extends Controller {
  static targets = [ "text", "menu", "fields", "ready" ]
  static values = { name: String }

  // A menu stays as it is while the page around it is drawn again. A page that comes with this mark would have the menu
  // taken out for a moment, which closes it. One about another event or another destination takes its place.
  menuTargetConnected(menu) {
    menu.toggleAttribute("data-turbo-permanent", true)
    this.menuTargets.filter((other) => !this.hasButtonFor(other)).forEach((other) => other.remove())
  }

  hasButtonFor(menu) {
    return Boolean(this.element.querySelector(`[popovertarget="${menu.id}"]`))
  }

  // A pill that postie made for what a person typed.
  readyTargetConnected(currentTarget) {
    this.insert({ currentTarget })
  }

  // A form takes the text along as it is at that moment.
  write({ formData }) {
    formData.set(this.nameValue, JSON.stringify(partsIn(this.textTarget)))
  }

  // In the room below the words, a person goes on at their end.
  enter(event) {
    const { textTarget: text } = this
    if (event.target !== text || event.shiftKey || event.clientY <= bottomOf(text)) return

    event.preventDefault()
    select(text, caretAtEnd(text))
  }

  // The menu takes the caret away, and a browser gives the focus back without it.
  leave() {
    const selection = getSelection()
    if (selection.rangeCount && this.textTarget.contains(selection.anchorNode)) this.caret = selection.getRangeAt(0).cloneRange()
  }

  comeBack({ newState }) {
    const isLeft = document.activeElement === document.body || document.activeElement === this.textTarget
    if (newState === "closed" && this.caret && isLeft) select(this.textTarget, this.caret)
  }

  // Words, line breaks and pills, whatever a person presses, pastes or drops.
  keepPlain(event) {
    const { inputType, dataTransfer } = event

    if (inputType === "insertParagraph") {
      event.preventDefault()
      document.execCommand("insertLineBreak")
    } else if (inputType === "insertFromDrop") {
      event.preventDefault()
      writeAt(this.textTarget, asRange(event.getTargetRanges()[0]), plainFrom(dataTransfer))
    } else if (inputType.startsWith("format")) {
      event.preventDefault()
    }
  }

  paste(event) {
    event.preventDefault()
    writeAt(this.textTarget, getSelection().getRangeAt(0), plainFrom(event.clipboardData))
  }

  // A key right after it is for the menu, so it opens only once its fields are there.
  pickWithSlash(event) {
    const isLoaded = this.fieldsTarget.querySelector("input")
    if (event.key !== "/" || event.isComposing || !takesSlash(this.textTarget) || !isLoaded) return

    event.preventDefault()
    this.fieldsTarget.showPopover({ source: this.textTarget })
  }

  // A second one writes it.
  writeSlash(event) {
    if (event.key !== "/" || event.target.value) return

    event.preventDefault()
    this.fieldsTarget.hidePopover()
    writeAt(this.textTarget, this.caret, "/")
    this.caret = null
  }

  insert({ currentTarget }) {
    this.put(currentTarget, currentTarget.dataset.pill)
  }

  insertField({ currentTarget }) {
    this.put(currentTarget, pillOf(currentTarget).outerHTML)
  }

  put(row, html) {
    row.closest("[popover]").hidePopover()
    insertPill(this.textTarget, this.caret ?? caretAtEnd(this.textTarget), html)
    this.caret = null
  }
}

function bottomOf(text) {
  const range = document.createRange()
  range.selectNodeContents(text)
  return range.getBoundingClientRect().bottom || text.getBoundingClientRect().top
}

function asRange({ startContainer, startOffset, endContainer, endOffset }) {
  const range = document.createRange()
  range.setStart(startContainer, startOffset)
  range.setEnd(endContainer, endOffset)
  return range
}

function plainFrom(data) {
  const html = data.getData("text/html")
  return html.includes("flow-pill") ? cleaned(html) : escaped(data.getData("text/plain"))
}

function escaped(words) {
  const element = document.createElement("div")
  element.textContent = words
  return element.innerHTML.replace(/\r?\n/g, "<br>")
}

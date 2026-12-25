import { Controller } from "@hotwired/stimulus"

// The setup of a destination. Another kind has other fields, which come in a frame. A field that belongs to one choice of
// another shows with that choice. A disabled fieldset is hidden, and the form neither asks for its field nor sends it.
export default class extends Controller {
  static targets = [ "choice", "only", "kind", "name", "silence" ]

  // Turbo and the browser keep a page with the kind that a person picked last, though its fields never came.
  connect() {
    this.nameKind()
    this.choose()
  }

  onlyTargetConnected() {
    this.choose()
  }

  choose() {
    for (const only of this.onlyTargets) {
      only.disabled = Object.entries(JSON.parse(only.dataset.setupOnly)).some(([ name, value ]) => this.element.elements[name].value !== value)
    }
  }

  // The kind is in the URL, so that a reload has it too.
  ask({ target: { form, value } }) {
    this.silenceTarget.hidden = true
    Turbo.visit(`${form.action}?kind=${value}`, { frame: "destination-setup", action: "replace" })
  }

  // A name that postie gave is that of the kind. One that a person typed stays.
  follow() {
    const { nameTarget: name, kindTarget: kind } = this
    if (name.value === name.dataset.given) name.value = name.dataset.given = kind.selectedOptions[0].text
  }

  // Only postie answers with the fields of a kind. While it restarts, an error page comes or nothing, and the form stays as it was.
  keep() {
    if (!this.hasKindTarget) return

    this.nameKind()
    this.silenceTarget.hidden = false
  }

  // That of the fields.
  nameKind() {
    if (this.hasKindTarget) this.kindTarget.value = this.element.elements.kind.value
  }
}

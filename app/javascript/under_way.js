import { Turbo } from "@hotwired/turbo-rails"

const forms = new Set()

// Turbo does one thing at a time: a visit gives up the visit or the form before it, without a word. So a page asks here before it
// reads itself again, and waits for what a person pressed. A form in a frame would go on, but the page that comes could be from
// before it. Another page has no such form, and does not wait for it.
export function underWay() {
  const { currentVisit, formSubmission } = Turbo.navigator
  return Boolean(currentVisit) || [ ...forms ].some((form) => form === formSubmission || form.formElement.isConnected)
}

addEventListener("turbo:submit-start", ({ detail }) => forms.add(detail.formSubmission))

// A form ends with its own answer, whatever else ends meanwhile, such as another form or the first load of the page. An answer that
// is a page leads on: to a visit, or to a refusal that Turbo shows once all of it is here, and as a morph that keeps the refusal
// out of the editor if the page read itself again meanwhile. After a stream, which is read at once, no answer, or one for a frame
// alone, the person is still here.
addEventListener("turbo:submit-end", ({ detail: { formSubmission, fetchResponse } }) => {
  const end = () => forms.delete(formSubmission)
  const page = fetchResponse?.isHTML && !fetchResponse.contentType.startsWith("text/vnd.turbo-stream.html")

  if (page && formSubmission === Turbo.navigator.formSubmission) {
    for (const name of [ "turbo:visit", "turbo:render" ]) addEventListener(name, end, { once: true })
  } else {
    end()
  }
})

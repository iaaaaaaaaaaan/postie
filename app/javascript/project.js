// Says in a cookie of which project the page is that a person looks at. A page of no project stands around that one, and "/"
// leads to it. A page says so when it is opened, and before it asks for another page, so the last of several tabs counts. One
// that only looks again by itself says nothing.
let opened

function sayProject() {
  const project = document.querySelector("meta[name=project]")?.content
  if (project) document.cookie = `project_id=${project}; path=/; max-age=31536000; samesite=lax`
}

// Another place on the same page is no other page.
function pageOf(address) {
  return address.split("#")[0]
}

document.addEventListener("turbo:load", () => {
  if (pageOf(location.href) !== opened) sayProject()
  opened = pageOf(location.href)
})

document.addEventListener("turbo:before-fetch-request", ({ detail }) => {
  if (pageOf(detail.url.href) !== pageOf(location.href)) sayProject()
})

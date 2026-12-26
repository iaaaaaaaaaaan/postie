// What the page asks the server: the request that a transform makes of an event, and to send it for real.
export async function ask(url, fields, signal) {
  const response = await fetch(url, {
    method: "POST", signal, body: new URLSearchParams(fields),
    headers: { accept: "application/json", "x-csrf-token": document.querySelector('meta[name="csrf-token"]')?.content || "" }
  })
  if (!response.ok) throw new Error(response.statusText)
  return response.json()
}

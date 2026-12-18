// What the page asks the server: what a transform makes of events, and to send one for real.
export async function ask(url, body, signal) {
  const response = await fetch(url, {
    method: "POST", signal, body: JSON.stringify(body),
    headers: { accept: "application/json", "content-type": "application/json", "x-csrf-token": document.querySelector('meta[name="csrf-token"]')?.content || "" }
  })
  if (!response.ok) throw new Error(response.statusText)
  return response.json()
}

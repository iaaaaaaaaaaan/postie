// What the page asks the server: what a transform makes of events, and to send one for real.
export async function ask(url, fields, signal) {
  const body = new URLSearchParams(Object.entries(fields).flatMap(([ name, value ]) => Array.isArray(value) ? value.map((item) => [ `${name}[]`, item ]) : [ [ name, value ] ]))
  const response = await fetch(url, {
    method: "POST", signal, body,
    headers: { accept: "application/json", "x-csrf-token": document.querySelector('meta[name="csrf-token"]')?.content || "" }
  })
  if (!response.ok) throw new Error(response.statusText)
  return response.json()
}

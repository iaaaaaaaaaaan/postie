// Says in a cookie in which zone this browser is: at first, before each request of Turbo, and when a person comes back to
// the page, as after a trip.
function sayZone() {
  const { timeZone } = Intl.DateTimeFormat().resolvedOptions()
  document.cookie = `time_zone=${encodeURIComponent(timeZone)}; path=/; max-age=31536000; samesite=lax`
}

sayZone()
document.addEventListener("turbo:before-fetch-request", sayZone)
document.addEventListener("visibilitychange", sayZone)

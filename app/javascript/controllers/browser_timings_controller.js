import { Controller } from "@hotwired/stimulus"

const key = "cragmont.browserTimings"

function readVisits() {
  return JSON.parse(sessionStorage.getItem(key))
}

function capture(kind, duration, wait) {
  const page = document.body.dataset.timingPage
  try {
    if (!sessionStorage.getItem(key)) return
    if (!page) return sessionStorage.removeItem(key)
    if (page.startsWith("admin/memory")) return
    const visits = readVisits()
    if (!visits || !Number.isFinite(duration) || duration <= 0) return
    visits.unshift({page, kind, duration: Math.round(duration), wait: Math.round(wait)})
    sessionStorage.setItem(key, JSON.stringify(visits.slice(0, 10)))
  } catch {
    // Storage can be disabled. Navigation must still work.
  }
}

// Stimulus loads this module once. Listen across page changes, even when the
// dashboard itself is disconnected. Never store URLs or query strings.
document.addEventListener("turbo:load", event => {
  const timing = event.detail.timing
  if (timing?.visitStart) {
    capture("Turbo", timing.visitEnd - timing.visitStart, timing.requestEnd - timing.requestStart)
  }
})

function fullLoad() {
  const navigation = performance.getEntriesByType("navigation")[0]
  if (navigation) capture("Full load", navigation.loadEventEnd, navigation.responseStart)
}

if (document.readyState === "complete") fullLoad()
else window.addEventListener("load", () => setTimeout(fullLoad, 0), { once: true })

export default class extends Controller {
  static targets = ["button", "status", "visits"]

  connect() {
    this.render()
  }

  toggle() {
    try {
      if (readVisits()) sessionStorage.removeItem(key)
      else sessionStorage.setItem(key, "[]")
      this.render()
    } catch {
      this.unavailable()
    }
  }

  unavailable() {
    this.statusTarget.textContent = "Browser storage unavailable."
    this.buttonTarget.disabled = true
  }

  render() {
    this.visitsTarget.replaceChildren()
    try {
      const visits = readVisits()
      this.buttonTarget.textContent = visits ? "Stop and clear" : "Start browser check"
      this.statusTarget.textContent = visits ? "Recording this tab · " + visits.length + " visits" : "Browser check off"
      for (const visit of visits ?? []) {
        const item = document.createElement("li")
        const page = document.createElement("strong")
        page.textContent = visit.page
        const details = document.createElement("small")
        const label = visit.kind === "Turbo" ? "Request" : "Time to first byte"
        details.textContent = visit.kind + (Number.isFinite(visit.wait) ? " · " + label + " " + visit.wait + " ms" : "")
        item.append(page, visit.duration + " ms", details)
        this.visitsTarget.append(item)
      }
    } catch {
      this.unavailable()
    }
  }
}

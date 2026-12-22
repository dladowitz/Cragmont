import { Controller } from "@hotwired/stimulus"
import { pacificTimestamp } from "controllers/pacific_time"

export default class extends Controller {
  static targets = ["used", "percent", "remaining", "label", "status", "button"]
  static values = { url: String }

  connect() {
    this.refresh()
  }

  disconnect() {
    this.request?.abort()
    this.request = null
  }

  async refresh() {
    if (this.request) return
    const request = this.request = new AbortController()
    this.buttonTarget.disabled = true
    this.statusTarget.textContent = "Checking usage…"
    try {
      const response = await fetch(this.urlValue, {
        signal: request.signal, cache: "no-store", headers: { Accept: "application/json" }
      })
      if (!response.ok) throw new Error()
      const data = await response.json()
      if (request.signal.aborted) return
      if (data.unavailable) throw new Error()

      this.usedTarget.textContent = this.size(data.used)
      this.percentTarget.textContent = data.percent.toFixed(2) + "%"
      this.labelTarget.textContent = data.remaining < 0 ? "Over limit" : "Remaining"
      this.remainingTarget.textContent = this.size(Math.abs(data.remaining))
      this.statusTarget.textContent = "Measured " + pacificTimestamp(data.measured_at)
    } catch {
      if (request.signal.aborted) return
      this.usedTarget.textContent = "Unknown"
      this.percentTarget.textContent = this.remainingTarget.textContent = "Unknown"
      this.labelTarget.textContent = "Remaining"
      this.statusTarget.textContent = "Usage unavailable. Try again later."
    } finally {
      if (this.request === request) {
        this.request = null
        this.buttonTarget.disabled = false
      }
    }
  }

  size(bytes) {
    if (bytes < 1000) return bytes + " bytes"
    const [unit, divisor] = bytes >= 1e9 ? ["GB", 1e9] : bytes >= 1e6 ? ["MB", 1e6] : ["KB", 1e3]
    return (bytes / divisor).toLocaleString(undefined, { maximumFractionDigits: 3 }) + " " + unit
  }
}

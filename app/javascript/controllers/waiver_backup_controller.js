import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["button", "status"]

  connect() {
    this.label = this.buttonTarget.textContent
  }

  async download(event) {
    event.preventDefault()
    if (this.request) return

    const request = new AbortController()
    this.request = request
    this.buttonTarget.disabled = true
    this.buttonTarget.textContent = "Preparing ZIP…"
    this.statusTarget.textContent = "Your download will start automatically."

    try {
      const response = await fetch(this.element.action, {
        signal: request.signal, cache: "no-store", redirect: "error", headers: { Accept: "application/zip" }
      })
      if (!response.ok || !response.headers.get("Content-Type")?.startsWith("application/zip")) {
        throw new Error("Backup unavailable")
      }
      if (request.signal.aborted) return
      this.buttonTarget.textContent = "Downloading ZIP…"
      this.statusTarget.textContent = "ZIP download started."
      const zip = await response.blob()
      if (request.signal.aborted) return
      if (!zip.size) throw new Error("Empty backup")

      const link = document.createElement("a")
      link.href = URL.createObjectURL(zip)
      const disposition = response.headers.get("Content-Disposition")
      link.download = disposition?.match(/filename="([^"]+)"/)?.[1] || "cragmont-waivers.zip"
      link.click()
      setTimeout(() => URL.revokeObjectURL(link.href), 60_000)
      this.statusTarget.textContent = "ZIP download finished."
    } catch {
      if (!request.signal.aborted) this.statusTarget.textContent = "Couldn’t download the ZIP. Please try again."
    } finally {
      if (this.request === request) this.restoreButton()
    }
  }

  restoreButton() {
    this.request = null
    this.buttonTarget.disabled = false
    this.buttonTarget.textContent = this.label
  }

  reset() {
    this.request?.abort()
    this.restoreButton()
    this.statusTarget.textContent = ""
  }

  disconnect() {
    this.reset()
  }
}

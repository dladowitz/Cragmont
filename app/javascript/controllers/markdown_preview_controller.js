import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "source", "preview", "status" ]
  static values = { url: String }

  connect() {
    if (!this.sourceTarget.matches(":disabled")) this.queuePreview()
  }

  disconnect() {
    clearTimeout(this.timeout)
    this.request?.abort()
  }

  queuePreview() {
    clearTimeout(this.timeout)
    this.request?.abort()
    this.timeout = setTimeout(() => this.preview(), 250)
  }

  async preview() {
    if (!this.hasUrlValue) return

    const request = this.request = new AbortController()
    const body = new FormData()
    body.append("body", this.sourceTarget.value)

    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: { "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content || "" },
        body,
        signal: request.signal,
        redirect: "error"
      })
      if (!response.ok) throw new Error("Preview unavailable")
      const html = await response.text()
      if (request.signal.aborted) return
      this.previewTarget.innerHTML = html
      if (this.hasStatusTarget) this.statusTarget.textContent = "Updates as you type."
    } catch (error) {
      if (request.signal.aborted) return
      if (this.hasStatusTarget) this.statusTarget.textContent = "Preview unavailable. Edit the article to try again."
    }
  }
}

import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["form", "query", "results", "error"]

  disconnect() {
    this.cancel()
  }

  cancel() {
    clearTimeout(this.timer)
    this.request?.abort()
  }

  schedule() {
    this.cancel()
    this.timer = setTimeout(() => this.search(), this.queryTarget.value ? 160 : 0)
  }

  submit(event) {
    event.preventDefault()
    this.cancel()
    this.search()
  }

  async search() {
    const url = new URL(this.formTarget.action)
    url.search = new URLSearchParams(new FormData(this.formTarget))
    if (!this.queryTarget.value) url.searchParams.delete("q")
    const request = new AbortController()
    this.request = request
    this.errorTarget.hidden = true
    this.resultsTarget.setAttribute("aria-busy", "true")

    try {
      const response = await fetch(url, {
        signal: request.signal,
        headers: { "X-Requested-With": "XMLHttpRequest" },
        redirect: "error"
      })
      if (!response.ok) throw new Error("Search failed")
      const html = await response.text()
      if (request.signal.aborted) return
      this.resultsTarget.innerHTML = html
      history.replaceState(history.state, "", url)
    } catch {
      if (!request.signal.aborted) this.errorTarget.hidden = false
    } finally {
      if (!request.signal.aborted) this.resultsTarget.removeAttribute("aria-busy")
    }
  }
}

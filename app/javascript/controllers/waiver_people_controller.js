import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["search", "results", "selected", "status", "match", "person"]
  static values = { url: String }

  disconnect() {
    clearTimeout(this.timer)
    this.request?.abort()
  }

  search() {
    this.disconnect()
    this.resultsTarget.replaceChildren()
    const query = this.searchTarget.value.trim()
    this.statusTarget.textContent = query ? "Searching…" : ""
    if (query) this.timer = setTimeout(() => this.fetchMatches(query), 200)
  }

  async fetchMatches(query) {
    const url = new URL(this.urlValue, window.location.origin)
    url.searchParams.set("q", query)
    const request = this.request = new AbortController()
    try {
      const response = await fetch(url, { signal: request.signal, headers: { Accept: "application/json" } })
      if (!response.ok) throw new Error("Search unavailable")
      const matches = await response.json()
      if (request.signal.aborted) return

      const selected = new Set(Array.from(this.selectedTarget.querySelectorAll("input"), input => input.value))
      for (const user of matches) {
        if (selected.has(String(user.id))) continue
        const item = this.matchTarget.content.firstElementChild.cloneNode(true)
        item.dataset.id = user.id
        item.querySelector("strong").textContent = user.name
        item.querySelector(".muted").textContent = user.email
        item.querySelector("button").setAttribute("aria-label", "Add " + user.name)
        this.resultsTarget.append(item)
      }
      const count = this.resultsTarget.childElementCount
      this.statusTarget.textContent = count ? "" : (matches.length ? "Already added." : "No users found.")
    } catch (error) {
      if (!request.signal.aborted) this.statusTarget.textContent = "Search unavailable. Try again."
    }
  }

  navigate(event) {
    if (event.isComposing) return
    const matches = this.resultsTarget.querySelectorAll("button")
    if (event.key === "Enter") {
      event.preventDefault()
      if (matches.length === 1) matches[0].click()
      else matches[0]?.focus()
    } else if (event.key === "ArrowDown" && matches.length) {
      event.preventDefault()
      matches[0].focus()
    }
  }

  add(event) {
    const match = event.currentTarget.closest("li")
    const name = match.querySelector("strong").textContent
    const person = this.personTarget.content.firstElementChild.cloneNode(true)
    person.querySelector("input").value = match.dataset.id
    person.querySelector("span").textContent = name
    person.querySelector("button").setAttribute("aria-label", "Remove " + name)
    this.selectedTarget.append(person)
    this.clear()
  }

  remove(event) {
    event.currentTarget.closest("li").remove()
    this.clear()
  }

  clear() {
    this.searchTarget.value = ""
    this.search()
    this.searchTarget.focus({ preventScroll: true })
  }
}

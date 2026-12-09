import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["search", "row", "results", "status"]

  connect() {
    this.filter()
  }

  filter() {
    const query = this.searchTarget.value.trim().toLowerCase()
    let hasMatches = false

    for (const row of this.rowTargets) {
      const matches = row.dataset.searchText.includes(query)
      row.hidden = !matches
      hasMatches ||= matches
    }

    this.resultsTarget.hidden = !hasMatches
    this.statusTarget.textContent = hasMatches ? "" : "No users found."
  }
}

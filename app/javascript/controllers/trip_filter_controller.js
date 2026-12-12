import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["summary"]

  update({ currentTarget: form }) {
    const checked = form.querySelectorAll("input:checked")
    const labels = Array.from(checked, input => input.labels[0].textContent.trim())
    this.summaryTarget.textContent = labels.join(", ") || "No statuses selected"

    clearTimeout(this.timer)
    this.timer = setTimeout(() => form.requestSubmit(), 120)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}

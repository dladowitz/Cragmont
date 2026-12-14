import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["day", "marker", "result"]
  static values = { labels: Array }

  connect() {
    if (this.hasDayTarget) this.update()
  }

  update() {
    const index = this.dayTarget.valueAsNumber
    const x = 600 * index / this.dayTarget.max
    this.markerTarget.setAttribute("x1", x)
    this.markerTarget.setAttribute("x2", x)
    this.resultTarget.textContent = this.labelsValue[index]
    this.dayTarget.setAttribute("aria-valuetext", this.labelsValue[index])
  }
}

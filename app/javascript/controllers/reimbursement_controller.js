import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["campground", "conditional", "marker"]

  connect() {
    this.refresh()
  }

  refresh() {
    const required = this.campgroundTarget.selectedOptions[0]?.dataset.yosemite === "true"
    this.conditionalTargets.forEach(input => input.required = required)
    this.markerTargets.forEach(marker => marker.hidden = !required)
  }
}

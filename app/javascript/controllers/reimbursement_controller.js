import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["campground", "conditional", "marker", "removal", "upload", "uploadMarker"]

  connect() {
    this.refresh()
  }

  refresh() {
    const required = this.campgroundTarget.selectedOptions[0]?.dataset.confirmationRequired === "true"
    this.conditionalTargets.forEach(input => input.required = required)
    this.markerTargets.forEach(marker => marker.hidden = !required)
    if (this.hasUploadTarget) {
      const needsUpload = required && this.removalTargets.every(box => box.checked)
      this.uploadTarget.required = needsUpload
      this.uploadMarkerTarget.hidden = !needsUpload
    }
  }
}

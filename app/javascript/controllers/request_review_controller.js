import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["field", "status", "tab", "preview", "image"]

  showReceipt({ currentTarget }) {
    const index = this.tabTargets.indexOf(currentTarget)
    this.tabTargets.forEach((tab, i) => tab.setAttribute("aria-pressed", i === index))
    this.imageTargets.forEach((image, i) => { image.hidden = i !== index })
    this.previewTarget.scrollTop = 0
  }

  formatFee({ target }) {
    if (target.validity.valid && Number.isFinite(target.valueAsNumber)) {
      target.value = target.valueAsNumber.toFixed(2)
    }
  }

  progress() {
    const count = this.fieldTargets.filter(input => input.checked).length
    this.statusTarget.textContent = count + " of " + this.fieldTargets.length + " checked · Unsaved changes"
  }
}

import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["picker", "dialog", "account", "confirm"]

  open() {
    if (!this.pickerTarget.reportValidity() || this.dialogTarget.open || this.pending) return
    this.reviewed = this.pickerTarget.value
    this.accountTarget.textContent = this.pickerTarget.selectedOptions[0].textContent
    this.dialogTarget.showModal()
  }

  cancel() {
    this.dialogTarget.close()
  }

  guard(event) {
    if (this.pending || !this.dialogTarget.open || event.submitter !== this.confirmTarget ||
        !this.reviewed || this.reviewed !== this.pickerTarget.value) {
      event.preventDefault()
      return
    }
    this.pending = true
  }

  reset(event) {
    if (event.type === "turbo:submit-end") this.pending = false
    this.reviewed = null
    this.dialogTarget.close()
  }
}

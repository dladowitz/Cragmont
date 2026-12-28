import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "confirm"]

  open() {
    if (this.submitted || !this.element.reportValidity()) return
    this.confirmTarget.disabled = false
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  submit(event) {
    if (this.submitted || (this.hasDialogTarget && (!this.dialogTarget.open || event.submitter !== this.confirmTarget))) {
      event.preventDefault()
      return
    }
    this.submitted = true
    this.confirmTarget.disabled = true
  }
}

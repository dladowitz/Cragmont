import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog"]

  confirm(event) {
    if (this.element.elements["user[member]"].value !== "false") return
    if (event.submitter?.name === "confirm_group_removal" && this.dialogTarget.open) {
      this.dialogTarget.close()
      return
    }

    event.preventDefault()
    this.dialogTarget.showModal()
  }

  cancel() {
    this.dialogTarget.close()
  }
}

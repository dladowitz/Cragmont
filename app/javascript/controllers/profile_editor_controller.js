import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["account", "form"]
  static values = { invalid: Boolean }

  connect() {
    this.update()
  }

  update() {
    // Leave unsaved edits in the original tab without caching private fields.
    const edited = this.invalidValue || Array.from(this.formTarget.elements).some(
      field => field instanceof HTMLInputElement &&
        (field.type === "checkbox" ? field.checked !== field.defaultChecked : field.value !== field.defaultValue)
    )
    const link = this.accountTarget
    if (edited) {
      link.target = "_blank"
      link.setAttribute("aria-description", "Opens in a new tab to keep your unsaved profile changes.")
    } else {
      link.removeAttribute("target")
      link.removeAttribute("aria-description")
    }
  }
}

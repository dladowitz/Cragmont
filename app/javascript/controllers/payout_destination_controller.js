import { Controller } from "@hotwired/stimulus"

const placeholders = {
  PAYPAL_ME: "ahonnold",
  USER_HANDLE: "ahonnold",
  EMAIL: "ahonnold@gmail.com",
  PHONE: "4086661111"
}

const handlePatterns = {
  PAYPAL_ME: String.raw`\s*(?![0-9]{7,15}\s*$)[A-Za-z0-9]{1,20}\s*`,
  USER_HANDLE: String.raw`\s*[A-Za-z0-9_\-]{1,63}\s*`
}

export default class extends Controller {
  connect() {
    this.key = null
    this.identifiers = {}
    this.updatePlaceholder()
  }

  updatePlaceholder() {
    const fields = this.element.elements
    const wallet = fields["payout_destination[wallet]"].value
    const type = fields[`payout_destination[${wallet}_recipient_type]`]?.value
    const identifier = fields["payout_destination[identifier]"]
    const key = wallet && `${wallet}:${type}`
    if (this.key && this.key !== key) {
      this.clearError()
      this.identifiers[this.key] = identifier.value
      identifier.value = this.identifiers[key] ?? ""
    }
    this.key = key
    this.handleError = handlePatterns[type] && identifier.dataset[`${wallet}Error`]
    this.element.querySelector(".payout-handle-prefix").hidden = !this.handleError
    if (this.handleError) {
      identifier.type = "text"
      identifier.pattern = handlePatterns[type]
      identifier.title = this.handleError
    } else if (wallet === "paypal" && type === "EMAIL") {
      identifier.type = "email"
      identifier.pattern = String.raw`.+@.+\.(?:[a-zA-Z]{2,63}|[xX][nN]--[a-zA-Z0-9\-]{1,58}[a-zA-Z0-9])`
      identifier.title = "Enter a complete PayPal email address, like name@example.com."
    } else {
      identifier.type = "text"
      identifier.removeAttribute("pattern")
      identifier.removeAttribute("title")
    }
    identifier.inputMode = { EMAIL: "email", PHONE: "tel" }[type] ?? "text"
    identifier.placeholder = placeholders[type] ?? ""
  }

  editIdentifier({ target }) {
    this.clearError()
    if (!this.handleError) return

    // A pasted handle can include the prefix already displayed by the field.
    const prefix = target.value.match(/^\s*@+/)?.[0]
    if (prefix) target.setRangeText("", 0, prefix.length, "preserve")
  }

  showHandleError(event) {
    if (!this.handleError) return

    event.preventDefault()
    const error = this.element.querySelector("#payout-identifier-error")
    error.textContent = this.handleError
    error.hidden = false
    event.target.setAttribute("aria-invalid", "true")
    event.target.setAttribute("aria-describedby", "payout-identifier-hint payout-identifier-error")
    event.target.focus()
  }

  clearError() {
    const identifier = this.element.elements["payout_destination[identifier]"]
    this.element.querySelector("#payout-identifier-error").hidden = true
    identifier.removeAttribute("aria-invalid")
    identifier.setAttribute("aria-describedby", "payout-identifier-hint")
  }
}

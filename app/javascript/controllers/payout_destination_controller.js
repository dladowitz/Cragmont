import { Controller } from "@hotwired/stimulus"

const placeholders = {
  PAYPAL_ME: "ahonnold",
  USER_HANDLE: "ahonnold",
  EMAIL: "ahonnold@gmail.com",
  PHONE: "4086661111"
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
    const key = wallet === "paypal" ? wallet + ":" + type : wallet
    if (this.key && this.key !== key) {
      this.identifiers[this.key] = identifier.value
      identifier.value = this.identifiers[key] ?? ""
    }
    this.key = key
    if (wallet === "paypal" && type === "EMAIL") {
      identifier.type = "email"
      identifier.pattern = String.raw`.+@.+\.(?:[a-zA-Z]{2,63}|[xX][nN]--[a-zA-Z0-9\-]{1,58}[a-zA-Z0-9])`
      identifier.title = "Enter a complete PayPal email address, like name@example.com."
    } else {
      identifier.type = "text"
      identifier.removeAttribute("pattern")
      identifier.removeAttribute("title")
    }
    identifier.inputMode = wallet === "paypal" ? ({ EMAIL: "email", PHONE: "tel" }[type] ?? "text") : "text"
    identifier.placeholder = placeholders[type] ?? ""
  }
}

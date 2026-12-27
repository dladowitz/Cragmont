import { Controller } from "@hotwired/stimulus"

const placeholders = {
  PAYPAL_ME: "ahonnold",
  USER_HANDLE: "ahonnold",
  EMAIL: "ahonnold@gmail.com",
  PHONE: "4086661111"
}

export default class extends Controller {
  connect() {
    this.wallet = null
    this.identifiers = {}
    this.updatePlaceholder()
  }

  updatePlaceholder() {
    const fields = this.element.elements
    const wallet = fields["payout_destination[wallet]"].value
    const type = fields[`payout_destination[${wallet}_recipient_type]`]?.value
    const identifier = fields["payout_destination[identifier]"]
    if (this.wallet && this.wallet !== wallet) {
      this.identifiers[this.wallet] = identifier.value
      identifier.value = this.identifiers[wallet] ?? ""
    }
    this.wallet = wallet
    identifier.placeholder = placeholders[type] ?? ""
  }
}

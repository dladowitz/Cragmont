import { Controller } from "@hotwired/stimulus"

const placeholders = {
  USER_HANDLE: "ahonnold",
  EMAIL: "ahonnold@gmail.com",
  PHONE: "4086661111"
}

export default class extends Controller {
  connect() {
    this.updatePlaceholder()
  }

  updatePlaceholder() {
    const fields = this.element.elements
    const wallet = fields["payout_destination[wallet]"].value
    const type = fields[`payout_destination[${wallet}_recipient_type]`]?.value
    fields["payout_destination[identifier]"].placeholder = placeholders[type] ?? ""
  }
}

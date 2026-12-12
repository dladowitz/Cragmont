import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["cards"]

  connect() {
    this.update()
  }

  update() {
    const enabled = this.element.elements.payment_provider.value === "paypal"
    this.cardsTarget.hidden = !enabled
    this.cardsTarget.disabled = !enabled
  }
}

import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["cards", "reconciliation"]

  connect() {
    this.update()
  }

  update() {
    const enabled = this.element.elements.payment_provider.value === "paypal"
    this.reconciliationTarget.hidden = !enabled
    this.cardsTarget.hidden = !enabled
    this.cardsTarget.disabled = !enabled
  }
}

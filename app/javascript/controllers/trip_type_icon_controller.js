import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    const field = document.querySelector("#admin-trip-form [name='trip[trip_type]']")
    if (!field) return

    const icon = this.element.querySelector(".trip-type-icon")
    const update = () => { icon.dataset.tripType = field.value }
    // The form stores the selected type in a hidden field, which emits no change event.
    this.observer = new MutationObserver(update)
    this.observer.observe(field, { attributes: true, attributeFilter: ["value"] })
    update()
  }

  disconnect() {
    this.observer?.disconnect()
  }
}

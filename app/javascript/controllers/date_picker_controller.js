import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { defaultFrom: String }

  show(event) {
    const input = event.currentTarget
    if (typeof input.showPicker !== "function") return

    const defaultDate = this.hasDefaultFromValue && !input.value && !input.validity.badInput
      ? input.form?.elements.namedItem(this.defaultFromValue)?.value
      : null

    if (defaultDate) input.value = defaultDate

    try {
      input.showPicker()
    } catch (_error) {
      if (defaultDate) input.value = ""
      input.focus()
    }
  }
}

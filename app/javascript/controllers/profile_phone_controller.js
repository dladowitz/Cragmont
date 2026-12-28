import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  format(event) {
    // Wait for a complete number. Don't reinsert punctuation during deletion.
    if (event.isComposing || event.inputType?.startsWith("delete")) return

    const input = this.element
    const match = input.value.trim().match(/^(?:\+?1[\s.-]*)?\(?([2-9]\d{2})\)?[\s.-]*(\d{3})[\s.-]*(\d{4})$/)
    if (!match) return

    const formatted = "(" + match[1] + ") " + match[2] + "-" + match[3]
    if (input.value === formatted) return

    // Anchor the caret to the remaining digits, even when removing a +1 prefix.
    const remaining = input.value.slice(input.selectionStart).replace(/\D/g, "").length
    input.value = formatted
    const digits = [...formatted.matchAll(/\d/g)]
    const offset = remaining === 0 ? formatted.length : digits[10 - remaining]?.index ?? 0
    input.setSelectionRange(offset, offset)
  }
}

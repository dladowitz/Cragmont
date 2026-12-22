import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    if (CSS.supports("field-sizing", "content")) return

    // Recalculate wrapping in browsers without native content sizing.
    this.observer = new ResizeObserver(([entry]) => {
      if (entry.contentRect.width === this.width) return
      this.width = entry.contentRect.width
      this.fit()
    })
    this.observer.observe(this.element)
    this.fit()
  }

  disconnect() {
    this.observer?.disconnect()
  }

  fit() {
    if (!this.observer) return
    const field = this.element
    field.style.height = "auto"
    field.style.height = (field.scrollHeight + field.offsetHeight - field.clientHeight) + "px"
  }
}

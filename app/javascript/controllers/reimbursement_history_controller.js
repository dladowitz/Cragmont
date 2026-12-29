import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  preservePosition() {
    // A shorter result set can otherwise force the browser to scroll up.
    const top = this.element.getBoundingClientRect().top
    this.element.style.minHeight = `${Math.max(0, window.innerHeight - top)}px`
  }

  focusFilter() {
    this.element.querySelector(".request-status-links [aria-current]")?.focus({ preventScroll: true })
  }

  fallback(event) {
    event.preventDefault()
    event.detail.visit(event.detail.response)
  }
}

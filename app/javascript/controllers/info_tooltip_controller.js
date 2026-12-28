import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["tip"]

  hover(event) {
    if (event.pointerType === "mouse") this.show()
  }

  leave(event) {
    if (event.pointerType === "mouse" && !this.pinned && !this.element.matches(":focus-within")) this.hide()
  }

  reposition() {
    if (!this.tipTarget.hidden) this.show()
  }

  show() {
    const tip = this.tipTarget
    tip.hidden = false
    const trigger = this.element.getBoundingClientRect()
    const left = Math.max(8, Math.min(trigger.left + (trigger.width - tip.offsetWidth) / 2,
      document.documentElement.clientWidth - tip.offsetWidth - 8))
    tip.style.left = `${left - trigger.left}px`
    const preferAbove = this.element.classList.contains("occupied-site") || trigger.bottom + tip.offsetHeight > window.innerHeight
    tip.classList.toggle("above", preferAbove && trigger.top > tip.offsetHeight)
  }

  toggle() {
    if (this.pinned) return this.hide()
    this.pinned = true
    this.show()
  }

  outside(event) {
    if (!this.element.contains(event.target)) this.hide()
  }

  hide() {
    this.pinned = false
    this.tipTarget.hidden = true
  }
}

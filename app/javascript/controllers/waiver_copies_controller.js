import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["earlier"]

  toggle({ currentTarget }) {
    const expanded = currentTarget.getAttribute("aria-expanded") === "true"
    currentTarget.setAttribute("aria-expanded", String(!expanded))
    this.earlierTargets.forEach(row => { row.hidden = expanded })
  }
}

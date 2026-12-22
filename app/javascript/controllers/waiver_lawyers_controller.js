import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["entry", "list", "template"]

  connect() {
    this.nextIndex = this.entryTargets.length
  }

  add() {
    const markup = this.templateTarget.innerHTML.replaceAll("NEW_LAWYER", String(this.nextIndex++))
    this.listTarget.insertAdjacentHTML("beforeend", markup)
    this.listTarget.lastElementChild.querySelector("input").focus()
  }

  remove(event) {
    const entry = event.currentTarget.closest(".waiver-lawyer")
    const next = entry.nextElementSibling || entry.previousElementSibling
    entry.remove()
    if (next) next.querySelector("input").focus()
    else this.add()
  }
}

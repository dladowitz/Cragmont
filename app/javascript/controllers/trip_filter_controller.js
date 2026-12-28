import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  update({ currentTarget: form }) {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => form.requestSubmit(), 120)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}

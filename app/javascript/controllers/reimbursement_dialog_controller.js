import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "frame", "content"]

  remember(event) {
    this.opener = event.currentTarget
  }

  contentTargetConnected(content) {
    this.finish()
    if (!this.dialogTarget.open) this.dialogTarget.showModal()
    content.querySelector("h2").focus()
  }

  submit(event) {
    if (this.saving) event.preventDefault()
    this.saving = true
  }

  finish() {
    this.saving = false
  }

  cancel(event) {
    if (this.saving) event.preventDefault()
  }

  close() {
    if (!this.saving) this.dialogTarget.close()
  }

  backdrop(event) {
    if (event.target === this.dialogTarget) this.close()
  }

  closed() {
    this.frameTarget.removeAttribute("src")
    this.frameTarget.replaceChildren()
    this.opener?.focus()
  }

  fallback(event) {
    event.preventDefault()
    event.detail.visit(event.detail.response)
  }
}

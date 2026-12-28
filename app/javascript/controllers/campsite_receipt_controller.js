import ModalController from "controllers/modal_controller"

export default class extends ModalController {
  static targets = ["cancel", "errors"]

  open(event) {
    // The browser queues the close event. Reset synchronously on a fresh open
    // so a quick reopen can't inherit old input or clear new input later.
    if (event && !this.dialogTarget.open) this.reset()
    super.open(event)
    this.dialogTarget.querySelector("[role=alert], select")?.focus({ preventScroll: true })
  }

  submit(event) {
    if (this.saving) return event.preventDefault()

    this.saving = true
    this.cancelTarget.disabled = true
  }

  finish() {
    this.saving = false
    this.cancelTarget.disabled = false
  }

  guardClose(event) {
    if (this.saving) event.preventDefault()
  }

  close() {
    if (!this.saving) super.close()
  }

  reset() {
    this.dialogTarget.querySelector("form").reset()
    if (this.hasErrorsTarget) this.errorsTarget.replaceChildren()
  }
}

import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["body", "dialog", "label", "url"]

  openLink() {
    const field = this.bodyTarget
    this.start = field.selectionStart
    this.end = field.selectionEnd
    const selection = field.value.slice(this.start, this.end)
    this.labelTarget.value = selection.trim()
    this.start += selection.length - selection.trimStart().length
    this.end = this.start + this.labelTarget.value.length
    this.urlTarget.value = ""
    this.clearError()
    this.dialogTarget.showModal()
    if (this.labelTarget.value) this.urlTarget.focus()
  }

  cancelLink() {
    this.dialogTarget.close()
  }

  clearError() {
    this.urlTarget.setCustomValidity("")
  }

  insertLink(event) {
    event.preventDefault()
    const url = new URL(this.urlTarget.value)
    if (!["https:", "http:"].includes(url.protocol)) {
      this.urlTarget.setCustomValidity("Enter a web address starting with https:// or http://.")
      this.urlTarget.reportValidity()
      return
    }

    const label = this.labelTarget.value.trim().replace(/[\\\[\]*_`]/g, "\\$&")
    const address = url.href.replaceAll("(", "%28").replaceAll(")", "%29")
    this.dialogTarget.close()
    const field = this.bodyTarget
    field.setRangeText("[" + label + "](" + address + ")", this.start, this.end, "end")
    field.focus()
    field.dispatchEvent(new Event("input", { bubbles: true }))
  }
}

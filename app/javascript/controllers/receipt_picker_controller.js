import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "list", "row", "errors", "failure", "reason", "fileError", "fileReason", "reading", "submit"]

  errorsTargetConnected(element) {
    const errors = element.querySelector(".form-errors")
    if (!errors) return
    errors.tabIndex = -1
    errors.focus()
  }

  guard(event) {
    if (!this.reader && this.fileErrorTarget.hidden) return

    event.preventDefault()
    event.stopPropagation()
    if (!this.fileErrorTarget.hidden) this.fileErrorTarget.focus()
  }

  submitting() {
    this.failureTarget.hidden = true
    this.errorsTarget.hidden = true
  }

  connectionFailed(event) {
    event.preventDefault()
    this.showFailure("The connection failed. We couldn’t confirm whether your request was saved.")
    // A file can become unavailable between selection and submission.
    this.checkFiles()
  }

  async checkFiles() {
    this.reader?.abort()
    this.fileErrorTarget.hidden = true
    this.readingTarget.hidden = false
    this.submitTarget.disabled = true
    // Check one file at a time. Keep the original input intact for Rails and retries.
    const reader = new FileReader()
    this.reader = reader
    for (const [index, file] of Array.from(this.inputTarget.files).entries()) {
      if (file.size > Number(this.inputTarget.dataset.limitBytes)) continue
      const result = await this.readFile(reader, file)
      if (reader !== this.reader) return
      if (result !== "ok") {
        this.fileReasonTarget.textContent = result === "slow"
          ? `Your browser is taking too long to read selected file ${index + 1}.`
          : `Your browser couldn’t read selected file ${index + 1}.`
        this.fileErrorTarget.hidden = false
        this.fileErrorTarget.focus()
        break
      }
    }
    this.reader = null
    this.readingTarget.hidden = true
    this.submitTarget.disabled = !this.fileErrorTarget.hidden
  }

  readFile(reader, file) {
    return new Promise(resolve => {
      const timeout = setTimeout(() => {
        resolve("slow")
        reader.abort()
      }, 2500)
      reader.onloadend = () => {
        clearTimeout(timeout)
        resolve(reader.result === null ? "failed" : "ok")
      }
      try {
        reader.readAsArrayBuffer(file)
      } catch {
        clearTimeout(timeout)
        resolve("failed")
      }
    })
  }

  disconnect() {
    this.reader?.abort()
    this.reader = null
  }

  checkResponse(event) {
    const response = event.detail.fetchResponse
    // A validation stream replaces only the errors, keeping the original file input.
    if (response.succeeded || response.contentType?.includes("text/vnd.turbo-stream.html")) return

    event.preventDefault()
    this.showFailure(response.statusCode === 413
      ? "The upload was too large. Choose smaller files or attach fewer at a time."
      : "The server couldn’t confirm whether your request was saved.")
  }

  showFailure(message) {
    this.reasonTarget.textContent = message
    this.failureTarget.hidden = false
    this.failureTarget.focus()
  }

  refresh() {
    const files = Array.from(this.inputTarget.files)
    this.listTarget.hidden = files.length === 0
    this.listTarget.replaceChildren(...files.map((file, index) => {
      const row = this.rowTarget.content.firstElementChild.cloneNode(true)
      row.querySelector("span").textContent = file.name
      const button = row.querySelector("button")
      button.dataset.index = index
      button.setAttribute("aria-label", "Remove selected receipt " + file.name)
      return row
    }))
    this.checkFiles()
  }

  remove(event) {
    const index = Number(event.currentTarget.dataset.index)
    const remaining = new DataTransfer()
    Array.from(this.inputTarget.files).forEach((file, i) => {
      if (i !== index) remaining.items.add(file)
    })
    this.inputTarget.files = remaining.files
    this.refresh()
    const buttons = this.listTarget.querySelectorAll("button")
    const next = buttons[index] || buttons[index - 1] || this.inputTarget
    next.focus()
  }
}

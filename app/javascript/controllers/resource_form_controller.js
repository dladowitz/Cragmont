import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { upload: String }
  static targets = ["link", "article", "body", "dialog", "label", "url",
    "imageDialog", "file", "thumbnail", "imageError", "insert"]

  toggle(event) {
    const article = event.target.value === "article"
    for (const [fieldset, visible] of [[this.articleTarget, article], [this.linkTarget, !article]]) {
      fieldset.hidden = !visible
      fieldset.disabled = !visible
    }
  }

  format({ params: { marker } }) {
    const field = this.bodyTarget
    let start = field.selectionStart
    const end = field.selectionEnd
    const block = marker.endsWith(" ")
    if (block && start > 0) start = field.value.lastIndexOf("\n", start - 1) + 1
    const selected = field.value.slice(start, end)
    const text = selected || (marker === "- " ? "List item" : marker === "## " ? "Heading" : "text")
    const replacement = block ? text.replace(/^(.+)$/gm, marker + "$1") : marker + text + marker
    this.replace(replacement, start, end)
    if (!selected) field.setSelectionRange(start + marker.length, start + marker.length + text.length)
  }

  openLink() {
    const field = this.bodyTarget
    this.start = field.selectionStart
    this.end = field.selectionEnd
    this.labelTarget.value = field.value.slice(this.start, this.end).trim()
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
    this.replace("[" + label + "](" + address + ")", this.start, this.end)
  }

  openImage() {
    this.start = this.bodyTarget.selectionStart
    this.end = this.bodyTarget.selectionEnd
    this.imageDialogTarget.showModal()
  }

  pasteImage(event) {
    const file = event.clipboardData.files[0]
    if (!file?.type.startsWith("image/")) return
    event.preventDefault()
    if (!this.imageDialogTarget.open) this.openImage()
    const transfer = new DataTransfer()
    transfer.items.add(file)
    this.fileTarget.files = transfer.files
    this.showImage()
    this.insertTarget.focus()
  }

  showImage() {
    const file = this.fileTarget.files[0]
    let error = ""
    if (file && !["image/png", "image/jpeg"].includes(file.type)) error = "Choose a PNG or JPEG image."
    else if (file?.size > 8 * 1024 * 1024) error = "The file is over 8 MB. Compress it or choose a smaller file."
    this.fileTarget.setCustomValidity(error)
    this.imageErrorTarget.hidden = true
    this.releaseThumbnail()
    if (file && !error) {
      this.thumbnailTarget.src = URL.createObjectURL(file)
      this.thumbnailTarget.hidden = false
    } else if (file) {
      this.fileTarget.reportValidity()
    }
  }

  releaseThumbnail() {
    if (this.thumbnailTarget.src) URL.revokeObjectURL(this.thumbnailTarget.src)
    this.thumbnailTarget.removeAttribute("src")
    this.thumbnailTarget.hidden = true
  }

  cancelImage() {
    this.imageDialogTarget.close()
  }

  resetImage() {
    this.uploadRequest?.abort()
    this.imageDialogTarget.querySelector("form").reset()
    this.fileTarget.setCustomValidity("")
    this.imageErrorTarget.hidden = true
    this.insertTarget.disabled = false
    this.releaseThumbnail()
  }

  disconnect() {
    this.uploadRequest?.abort()
    if (this.hasThumbnailTarget) this.releaseThumbnail()
  }

  async insertImage(event) {
    event.preventDefault()
    const data = new FormData()
    data.append("image", this.fileTarget.files[0])
    const request = this.uploadRequest = new AbortController()
    this.insertTarget.disabled = true
    this.imageErrorTarget.hidden = true
    try {
      const response = await fetch(this.uploadValue, {
        method: "POST", body: data, signal: request.signal, redirect: "error",
        headers: { "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content || "" }
      })
      const result = await response.json()
      if (request.signal.aborted || !this.imageDialogTarget.open) return
      if (!response.ok || !result.reference) {
        this.imageErrorTarget.textContent = result.error || "Upload failed. Try again."
        this.imageErrorTarget.hidden = false
        return
      }
      this.imageDialogTarget.close()
      this.replace("![](" + result.reference + ")", this.start, this.end)
    } catch {
      if (request.signal.aborted) return
      this.imageErrorTarget.textContent = "Upload failed. Check your connection and try again."
      this.imageErrorTarget.hidden = false
    } finally {
      this.insertTarget.disabled = false
    }
  }

  replace(text, start, end) {
    const field = this.bodyTarget
    field.setRangeText(text, start, end, "end")
    field.focus()
    field.dispatchEvent(new Event("input", { bubbles: true }))
  }
}

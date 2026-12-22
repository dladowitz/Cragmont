import ModalController from "controllers/modal_controller"

export default class extends ModalController {
  static targets = ["title", "frame", "status", "download"]

  async open(event) {
    this.clear()
    this.titleTarget.textContent = event.params.title
    this.statusTarget.textContent = "Loading PDF…"
    super.open(event)
    const request = new AbortController()
    this.request = request

    try {
      // Fetch only the selected copy. Download the exact bytes being previewed.
      const response = await fetch(event.currentTarget.href, {
        signal: request.signal, headers: { Accept: "application/pdf" }, redirect: "error", cache: "no-store"
      })
      if (!response.ok || !response.headers.get("Content-Type")?.startsWith("application/pdf")) {
        throw new Error("Missing PDF")
      }
      const pdf = await response.blob()
      if (request.signal.aborted) return

      this.url = URL.createObjectURL(pdf)
      const disposition = response.headers.get("Content-Disposition")
      this.downloadTarget.download = disposition?.match(/filename="([^"]+)"/)?.[1] || "waiver.pdf"
      this.downloadTarget.href = this.url
      this.downloadTarget.hidden = false
      if (navigator.pdfViewerEnabled === false) {
        this.statusTarget.textContent = "Your browser can’t preview PDFs. Download the waiver to view it."
        return
      }
      this.statusTarget.textContent = ""
      this.frameTarget.src = `${this.url}#toolbar=0&navpanes=0&view=FitH`
    } catch {
      if (!request.signal.aborted) this.statusTarget.textContent = "Couldn’t load this PDF. Close and try again."
    }
  }

  onClose() {
    // The close event can arrive after another copy has already opened.
    if (!this.dialogTarget.open) this.clear()
  }

  clear() {
    this.request?.abort()
    this.frameTarget.removeAttribute("src")
    this.downloadTarget.hidden = true
    this.downloadTarget.removeAttribute("href")
    if (this.url) URL.revokeObjectURL(this.url)
    this.url = null
  }

  disconnect() {
    if (this.hasDialogTarget) this.clear()
    super.disconnect()
  }
}

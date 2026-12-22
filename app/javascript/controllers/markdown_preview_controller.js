import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "source", "preview", "status", "size" ]
  static values = { url: String }

  connect() {
    if (!this.sourceTarget.matches(":disabled")) this.queuePreview()
  }

  disconnect() {
    clearTimeout(this.timeout)
    this.request?.abort()
  }

  format(event) {
    const input = this.sourceTarget
    const marker = event.currentTarget.dataset.marker
    const inline = marker.startsWith("*")
    let start = input.selectionStart
    let end = input.selectionEnd
    let selected = input.value.slice(start, end)
    if (selected.trim()) {
      // Double- and triple-click selections often include a space or a final newline.
      start += selected.length - selected.trimStart().length
      selected = selected.trim()
      end = start + selected.length
    } else {
      start = end
    }

    if (!inline) {
      start = input.value.slice(0, start).lastIndexOf("\n") + 1
      const nextLine = input.value.indexOf("\n", end)
      end = nextLine < 0 ? input.value.length : nextLine
    }
    const placeholder = marker === "## " ? "Heading" : "Item"
    const text = input.value.slice(start, end) || (inline ? "text" : placeholder)
    const replacement = text.split("\n").map(line => {
      if (!line.trim()) return line
      if (!inline) return marker + line
      return line.replace(/^(\s*)(.*?)(\s*)$/, (_, left, words, right) => left + marker + words + marker + right)
    }).join("\n")
    input.setRangeText(replacement, start, end)
    input.focus()
    input.setSelectionRange(start + marker.length, start + replacement.length - (inline ? marker.length : 0))
    input.dispatchEvent(new Event("input", { bubbles: true }))
  }

  resizeText() {
    const input = this.sourceTarget
    const prefix = { normal: "", large: "## ", "extra-large": "# " }[this.sizeTarget.value]
    const { selectionStart, selectionEnd } = input
    const start = input.value.slice(0, selectionStart).lastIndexOf("\n") + 1
    let end = selectionEnd
    if (end > start && input.value[end - 1] === "\n") end--
    const newline = input.value.indexOf("\n", end)
    end = newline < 0 ? input.value.length : newline
    const lines = input.value.slice(start, end).split("\n")
    const resized = lines.map(line => {
      if (lines.length > 1 && !line.trim()) return line
      return prefix + line.replace(/^#{1,6}[ \t]+/, "")
    })
    const replacement = resized.join("\n")
    const newStart = Math.max(start + prefix.length, selectionStart + resized[0].length - lines[0].length)
    const newEnd = Math.max(newStart, selectionEnd + replacement.length - (end - start))
    input.setRangeText(replacement, start, end)
    input.focus()
    input.setSelectionRange(newStart, newEnd)
    input.dispatchEvent(new Event("input", { bubbles: true }))
  }

  clearBlock() {
    this.previewTarget.querySelector(".preview-current-block")?.classList.remove("preview-current-block")
  }

  markBlock() {
    const input = this.sourceTarget
    const preview = this.previewTarget
    this.clearBlock()
    if (document.activeElement !== input) return

    const before = input.value.slice(0, input.selectionStart)
    const line = before.split("\n").length
    const current = input.value.slice(before.lastIndexOf("\n") + 1)
    const heading = current.match(/^(#{1,6})[ \t]+/)
    if (this.hasSizeTarget) this.sizeTarget.value = heading ? (heading[1].length === 1 ? "extra-large" : "large") : "normal"
    const blocks = preview.querySelectorAll(":is(p, li, h1, h2, h3, h4, h5, h6)[data-sourcepos]")
    for (const block of blocks) {
      const [start, end] = block.dataset.sourcepos.split("-").map(position => parseInt(position, 10))
      if (start <= line && line <= end) {
        block.classList.add("preview-current-block")
        break
      }
    }
  }

  queuePreview() {
    clearTimeout(this.timeout)
    this.request?.abort()
    this.timeout = setTimeout(() => this.preview(), 250)
  }

  async preview() {
    if (!this.hasUrlValue) return

    const request = this.request = new AbortController()
    const body = new FormData()
    body.append("body", this.sourceTarget.value)
    if (this.element.matches(".aligned-markdown-editor")) body.append("source_positions", "1")

    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: { "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content || "" },
        body,
        signal: request.signal,
        redirect: "error"
      })
      if (!response.ok) throw new Error("Preview unavailable")
      const html = await response.text()
      if (request.signal.aborted) return
      this.previewTarget.innerHTML = html
      if (this.previewTarget.querySelector("[data-sourcepos]")) this.markBlock()
      if (this.hasStatusTarget) this.statusTarget.textContent = "Updates as you type."
    } catch (error) {
      if (request.signal.aborted) return
      if (this.hasStatusTarget) this.statusTarget.textContent = "Preview unavailable. Edit the text to try again."
    }
  }
}

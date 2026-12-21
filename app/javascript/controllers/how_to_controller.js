import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["template", "list", "version", "role", "status", "marker", "removal", "removalTitle"]

  statusTargetConnected(status) {
    const published = status.dataset.published === "true"
    this.versionTarget.value = status.dataset.version
    this.markerTarget.hidden = !published
    this.requireRole()
  }

  async saveAsDraft({ currentTarget }) {
    const form = this.element.querySelector("form.admin-form")
    const data = new FormData(form)
    data.set("intent", "save_as_draft")
    const alert = this.element.querySelector("#how-to-status-error")
    alert.textContent = ""
    currentTarget.disabled = true
    form.inert = true
    try {
      const headers = { Accept: "application/json" }
      const csrf = document.querySelector('meta[name="csrf-token"]')
      if (csrf) headers["X-CSRF-Token"] = csrf.content
      const response = await fetch(form.action, {
        method: "POST", body: data, headers
      })
      const result = await response.json()
      if (response.ok && result.edit_url) {
        window.location.assign(result.edit_url)
        return
      }
      alert.textContent = result.error || "Could not save the draft. Check your changes and try again."
    } catch {
      alert.textContent = "Could not confirm the save. Check the article in another tab before trying again."
    }
    form.inert = false
    currentTarget.disabled = false
    currentTarget.focus()
  }

  requireRole() {

    this.roleTarget.required = !this.markerTarget.hidden && !this.roleTargets.some(role => role.checked)
  }

  connect() {
    // Older browsers need explicit heights when wrapping changes.
    if (!CSS.supports("field-sizing", "content")) {
      this.observer = new ResizeObserver(([entry]) => {
        if (entry.contentRect.width === this.lastWidth) return
        this.lastWidth = entry.contentRect.width
        this.fitAll()
      })
      this.observer.observe(this.element)
    }
    this.nextIndex = this.listTarget.childElementCount
    this.refresh()
  }

  disconnect() {
    this.observer?.disconnect()
    this.element.querySelectorAll(".how-to-step").forEach(step => this.releasePreview(step))
  }

  fitText({ target }) {
    if (!this.observer || !(target instanceof HTMLTextAreaElement)) return
    target.style.height = "auto"
    const borders = target.offsetHeight - target.clientHeight
    target.style.height = (target.scrollHeight + borders) + "px"
  }

  fitAll() {
    if (this.observer) this.element.querySelectorAll("textarea").forEach(target => this.fitText({ target }))
  }

  refresh() {
    this.fitAll()
    const steps = [...this.listTarget.children]
    steps.forEach((step, index) => {
      const label = "Step " + (index + 1)
      step.querySelector("h3").textContent = label
      step.querySelector(".how-to-screenshot").setAttribute("aria-label", "Enlarge screenshot for " + label)
      step.querySelector(".how-to-enlarged").setAttribute("aria-label", "Enlarged screenshot for " + label)
      step.querySelectorAll(".how-to-viewer img").forEach(image => image.alt = "Screenshot for " + label)
      step.querySelector('[data-action="how-to#up"]').disabled = index === 0
      step.querySelector('[data-action="how-to#down"]').disabled = index === steps.length - 1
      step.querySelector('[data-action="how-to#remove"]').disabled = steps.length === 1
    })
  }

  add() {
    this.listTarget.insertAdjacentHTML("beforeend", this.templateTarget.innerHTML.replaceAll("INDEX", this.nextIndex++))
    this.refresh()
    this.listTarget.lastElementChild.querySelector("textarea").focus()
  }

  up(event) {
    const step = event.target.closest("section")
    step.previousElementSibling.before(step)
    this.refresh()
    step.querySelector("textarea").focus()
  }

  down(event) {
    const step = event.target.closest("section")
    step.nextElementSibling.after(step)
    this.refresh()
    step.querySelector("textarea").focus()
  }

  remove(event) {
    this.pendingStep = event.currentTarget.closest(".how-to-step")
    const number = [...this.listTarget.children].indexOf(this.pendingStep) + 1
    this.removalTitleTarget.textContent = `Remove step ${number}?`
    this.removalTarget.returnValue = ""
    this.removalTarget.showModal()
  }

  finishRemoval() {
    const step = this.pendingStep
    this.pendingStep = null
    if (this.removalTarget.returnValue !== "remove" || step?.parentElement !== this.listTarget) return
    if (this.listTarget.childElementCount <= 1) return

    const next = step.nextElementSibling || step.previousElementSibling
    this.releasePreview(step)
    step.remove()
    this.refresh()
    next.querySelector("textarea").focus()
  }

  paste(event) {
    const file = event.clipboardData.files[0]
    if (!file?.type.startsWith("image/")) return
    event.preventDefault()
    const transfer = new DataTransfer()
    transfer.items.add(file)
    const input = event.target.closest("section").querySelector("input[type=file]")
    input.files = transfer.files
    input.dispatchEvent(new Event("change"))
  }

  clear(event) {
    const input = event.target.closest("section").querySelector("input[type=file]")
    input.value = ""
    input.dispatchEvent(new Event("change"))
  }

  releasePreview(step) {
    const url = step.querySelector(".how-to-screenshot img").src
    if (url.startsWith("blob:")) URL.revokeObjectURL(url)
  }

  preview(event) {
    const step = event.target.closest("section")
    const file = event.target.files[0]
    let error = ""
    if (file && !["image/png", "image/jpeg"].includes(file.type)) error = "Choose a PNG or JPEG screenshot."
    else if (file?.size > 8 * 1024 * 1024) error = "The file is over 8 MB. Compress it or choose a smaller file."
    event.target.setCustomValidity(error)
    if (error) {
      event.target.reportValidity()
      return
    }
    this.releasePreview(step)
    const url = file && URL.createObjectURL(file)
    step.querySelectorAll(".how-to-viewer img").forEach(image => {
      if (file) {
        image.src = url
      } else {
        image.removeAttribute("src")
      }
    })
    step.querySelector(".how-to-screenshot").hidden = !file
    step.querySelector(".how-to-remove").value = file ? "0" : "1"
    step.querySelector('[data-action="how-to#clear"]').hidden = !file
  }
}

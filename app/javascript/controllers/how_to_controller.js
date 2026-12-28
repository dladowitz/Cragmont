import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["heading", "title", "draftButton", "switch", "panel", "template", "list", "version", "role", "status", "marker", "removal", "removalTitle"]

  updateHeading() {
    if (!this.hasHeadingTarget) return
    const title = this.titleTarget.value.trim()
    this.headingTarget.textContent = title ? `Edit — ${title}` : "Edit article"
  }

  statusTargetConnected(status) {
    this.updateHeading()
    const published = status.dataset.published === "true"
    this.versionTarget.value = status.dataset.version
    this.markerTarget.hidden = !published
    for (const button of this.draftButtonTargets) button.hidden = !published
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
    this.nextIndex = Math.max(...this.listTargets.map(list => list.childElementCount))
    this.onInvalid = event => {
      const panel = this.panelTargets.find(panel => panel.contains(event.target))
      if (panel?.hidden && this.element.querySelector("form.admin-form :invalid") === event.target) {
        this.selectPanel(this.panelTargets.indexOf(panel))
      }
    }
    this.element.addEventListener("invalid", this.onInvalid, true)
    this.selectPanel(this.panelTargets.findIndex(panel => !panel.hidden))
  }

  switchVersion({currentTarget}) {
    this.selectPanel(this.switchTargets.indexOf(currentTarget))
  }

  selectPanel(index) {
    this.panelTargets.forEach((panel, i) => {
      panel.hidden = i !== index
      this.switchTargets[i].setAttribute("aria-pressed", String(i === index))
    })
    this.activeList = this.listTargets[index]
    this.activeTemplate = this.templateTargets[index]
    this.refresh()
  }

  disconnect() {
    this.element.removeEventListener("invalid", this.onInvalid, true)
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
    const steps = [...this.activeList.children]
    steps.forEach((step, index) => {
      const label = "Step " + (index + 1)
      step.querySelector("h3").textContent = label
      step.querySelector(".how-to-screenshot").setAttribute("aria-label", "Enlarge screenshot for " + label)
      step.querySelector(".how-to-enlarged").setAttribute("aria-label", "Enlarged screenshot for " + label)
      step.querySelectorAll(".how-to-viewer img").forEach(image => image.alt = "Screenshot for " + label)
      step.querySelector('[data-action="how-to#up"]').disabled = index === 0
      step.querySelector('[data-action="how-to#down"]').disabled = index === steps.length - 1
      step.querySelector('[data-action="how-to#remove"]').disabled = steps.length === 1 && this.activeList === this.listTargets[0]
    })
  }

  add() {
    this.activeList.insertAdjacentHTML("beforeend", this.activeTemplate.innerHTML.replaceAll("INDEX", this.nextIndex++))
    this.refresh()
    this.activeList.lastElementChild.querySelector("textarea").focus()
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
    const number = [...this.activeList.children].indexOf(this.pendingStep) + 1
    this.removalTitleTarget.textContent = `Remove step ${number}?`
    this.removalTarget.returnValue = ""
    this.removalTarget.showModal()
  }

  finishRemoval() {
    const step = this.pendingStep
    this.pendingStep = null
    if (this.removalTarget.returnValue !== "remove" || step?.parentElement !== this.activeList) return
    if (this.activeList.childElementCount <= 1 && this.activeList === this.listTargets[0]) return

    const next = step.nextElementSibling || step.previousElementSibling
    this.releasePreview(step)
    step.remove()
    this.refresh()
    const focus = next?.querySelector("textarea") || this.activeList.parentElement.querySelector('[data-action="how-to#add"]')
    focus.focus()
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

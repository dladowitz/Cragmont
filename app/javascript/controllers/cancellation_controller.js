import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["site", "all", "open", "dialog", "list", "confirm"]

  connect() {
    this.submitted = false
    this.update()
  }

  get eligible() {
    return this.siteTargets.filter(site => !site.disabled)
  }

  update() {
    this.openTarget.disabled = !this.eligible.some(site => site.checked)
    this.allTarget.disabled = !this.eligible.length
    this.allTarget.textContent = this.eligible.length && this.eligible.every(site => site.checked) ? "Clear selection" : "Select all eligible sites"
  }

  selectAll() {
    const select = this.eligible.some(site => !site.checked)
    this.eligible.forEach(site => site.checked = select)
    this.update()
  }

  open() {
    const selected = this.eligible.filter(site => site.checked)
    if (!selected.length) return

    this.listTarget.replaceChildren(...selected.map(site =>
      document.getElementById(`review-site-${site.value}`).content.cloneNode(true)
    ))
    this.listTarget.scrollTop = 0
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  submit(event) {
    if (event.submitter !== this.confirmTarget || !this.dialogTarget.open || this.submitted) event.preventDefault()
    else this.submitted = true
  }
}

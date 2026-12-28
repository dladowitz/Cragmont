import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["site", "open", "dialog", "list", "repayment", "unreimbursed", "confirm"]

  connect() {
    this.submitted = false
    this.update()
  }

  get selected() {
    return this.siteTargets.find(site => site.checked && !site.disabled)
  }

  update() {
    this.openTarget.disabled = !this.selected
  }

  open() {
    const site = this.selected
    if (!site) return
    this.reviewedSite = site
    const review = document.getElementById(`review-site-${site.value}`)
    this.listTarget.replaceChildren(review.content.cloneNode(true))
    this.repaymentTarget.hidden = review.dataset.repayment !== "true"
    this.unreimbursedTarget.hidden = !this.repaymentTarget.hidden
    this.listTarget.scrollTop = 0
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  submit(event) {
    if (event.submitter !== this.confirmTarget || !this.dialogTarget.open || this.submitted || this.selected !== this.reviewedSite) event.preventDefault()
    else this.submitted = true
  }
}

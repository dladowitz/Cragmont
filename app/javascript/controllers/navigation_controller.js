import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["toggle", "group", "adminHome"]

  connect() {
    if (!this.hasAdminHomeTarget) return

    this.mobile = window.matchMedia("(max-width: 980px)")
    this.updateMenu = () => this.positionAdminHome()
    this.mobile.addEventListener("change", this.updateMenu)
    this.updateMenu()
  }

  disconnect() {
    this.mobile?.removeEventListener("change", this.updateMenu)
  }

  positionAdminHome() {
    const home = this.adminHomeTarget
    const next = this.mobile.matches ? this.toggleTarget : this.element.querySelector(".admin-nav > form")
    if (home.nextElementSibling === next) return

    const focused = document.activeElement === home
    next.before(home)
    if (focused) home.focus({ preventScroll: true })
  }

  closeOutside(event) {
    this.groupTargets.forEach((group) => {
      if (!group.contains(event.target)) {
        group.open = false
        group.querySelectorAll("details[open]").forEach(child => child.open = false)
      }
    })
    if (!this.element.contains(event.target)) this.toggleTarget.checked = false
  }

  closeOnEscape(event) {
    const child = event.target.closest(".public-nav-dropdown details[open]")
    if (child) {
      child.open = false
      child.querySelector("summary").focus()
      return
    }
    const group = this.groupTargets.find((group) => group.open)
    if (group) {
      group.open = false
      group.querySelector("summary").focus()
    } else if (this.toggleTarget.checked) {
      this.toggleTarget.checked = false
      this.toggleTarget.focus()
    }
  }
}

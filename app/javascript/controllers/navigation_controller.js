import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["toggle", "group", "personalMenu", "adminHome"]

  connect() {
    if (this.hasAdminHomeTarget) {
      this.mobile = window.matchMedia("(max-width: 980px)")
      this.updateMenu = () => this.positionAdminHome()
    } else if (this.hasPersonalMenuTarget) {
      this.preparePersonalMenu()
      this.mobile = window.matchMedia("(max-width: 760px)")
      this.updateMenu = () => this.arrangeGroups(this.mobile.matches)
    } else {
      return
    }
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

  preparePersonalMenu() {
    // Keep the original order and labels across Turbo snapshot restores.
    this.groupTargets.forEach((group, index) => {
      group.dataset.desktopOrder ||= index + 1
      group.querySelectorAll("[data-mobile-label]").forEach((item) => {
        item.dataset.desktopLabel ||= item.textContent
      })
    })
  }

  arrangeGroups(mobile) {
    const menu = this.personalMenuTarget
    const order = mobile ? "mobileOrder" : "desktopOrder"
    const current = this.groupTargets
    const groups = [...current].sort((a, b) => a.dataset[order] - b.dataset[order])
    for (const item of menu.querySelectorAll("[data-mobile-label]")) {
      item.textContent = mobile ? item.dataset.mobileLabel : item.dataset.desktopLabel
    }
    if (groups.every((group, index) => group === current[index])) return

    // Move the existing disclosures so reading order and Tab order stay together.
    const focused = document.activeElement
    const restoreFocus = menu.contains(focused)
    menu.append(...groups)
    if (restoreFocus) {
      const target = mobile && !this.toggleTarget.checked ? this.toggleTarget : focused
      target.focus({ preventScroll: true })
    }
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
    const child = event.target.closest(".admin-submenu[open]")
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

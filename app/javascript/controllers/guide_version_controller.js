import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    this.select(this.element.dataset.selected || (window.matchMedia("(max-width: 760px)").matches ? "guide-mobile" : "guide-desktop"))
  }

  choose({ currentTarget }) {
    this.select(currentTarget.getAttribute("aria-controls"))
  }

  select(id) {
    this.element.dataset.selected = id
    for (const button of this.element.querySelectorAll("button")) {
      const panel = document.getElementById(button.getAttribute("aria-controls"))
      panel.hidden = panel.id !== id
      button.setAttribute("aria-pressed", String(!panel.hidden))
    }
    for (const link of this.element.closest(".how-to-article").querySelectorAll("[data-guide-download]")) {
      const url = new URL(link.href)
      if (id === "guide-mobile") url.searchParams.set("device", "mobile")
      else url.searchParams.delete("device")
      link.setAttribute("href", url.pathname + url.search)
    }
  }
}

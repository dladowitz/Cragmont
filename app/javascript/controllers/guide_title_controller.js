import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    this.fit = () => {
      const title = this.element
      title.style.removeProperty("font-size")
      if (title.matches(".resource-entry h2") && window.matchMedia("(max-width: 760px)").matches) return

      const text = title.firstElementChild
      const fits = () => text.getClientRects().length === 1 && title.scrollWidth <= title.clientWidth
      if (!title.clientWidth || fits()) return

      // Respect larger user font settings and let unusually long titles wrap.
      const root = parseFloat(getComputedStyle(document.documentElement).fontSize)
      let low = 0.8125
      let high = parseFloat(getComputedStyle(title).fontSize) / root
      if (high <= low) return
      while (high - low > 0.01) {
        const size = (low + high) / 2
        title.style.fontSize = `${size}rem`
        if (fits()) low = size
        else high = size
      }
      title.style.fontSize = `${low}rem`
    }
    this.observer = new ResizeObserver(([entry]) => {
      if (entry.contentRect.width === this.width) return
      this.width = entry.contentRect.width
      this.fit()
    })
    this.observer.observe(this.element)
    document.fonts.addEventListener("loadingdone", this.fit)
    this.fit()
  }

  disconnect() {
    this.observer.disconnect()
    document.fonts.removeEventListener("loadingdone", this.fit)
  }
}

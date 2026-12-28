import ModalController from "controllers/modal_controller"

export default class extends ModalController {
  static targets = ["trigger"]

  connect() {
    super.connect()
    const url = new URL(window.location.href)
    if (url.searchParams.get("new_trip") !== "1" || document.documentElement.hasAttribute("data-turbo-preview")) return

    // Consume a legacy New Trip link once, retaining any list filters.
    url.searchParams.delete("new_trip")
    window.history.replaceState(window.history.state, "", url)
    this.open()
  }

  open(event) {
    // Give the native dialog a focus return point, including on a legacy link.
    this.triggerTarget.focus({ preventScroll: true })
    super.open(event)
  }
}

import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["card", "status", "button", "advanced", "field", "submit", "wallet", "venmo"]
  static values = { advanced: Boolean, client: String, sandbox: Boolean, order: String, capture: String, return: String }

  async connect() {
    if (!this.clientValue) return this.unavailable()
    this.statusTarget.textContent = "Loading payment options…"

    try {
      await this.loadSdk()
      const components = []
      if (this.hasAdvancedTarget) components.push("card-fields")
      if (this.hasCardTarget) components.push("paypal-guest-payments")
      if (this.hasVenmoTarget) components.push("venmo-payments")
      const sdk = await window.paypal.createInstance({
        clientId: this.clientValue,
        components,
        pageType: "checkout"
      })
      const methods = await sdk.findEligibleMethods({ currencyCode: "USD" })
      if (!this.element.isConnected) return
      if (this.hasVenmoTarget && methods.isEligible("venmo")) this.setupVenmo(sdk)
      if (!this.hasAdvancedTarget && !this.hasCardTarget) return this.unavailable()
      if (this.advancedValue) {
        if (!methods.isEligible("advanced_cards")) return this.unavailable()
        this.mountFields(sdk)
        this.statusTarget.textContent = ""
        return
      }
      if (!methods.isEligible("card")) return this.unavailable()

      this.session = await sdk.createPayPalGuestOneTimePaymentSession({
        onApprove: data => this.capture(data.orderId),
        onComplete: () => {
          if (this.approved) window.location.assign(this.destination || this.returnValue)
          else this.reset()
        },
        onCancel: () => this.reset(),
        onError: () => this.failed()
      })
      this.cardTarget.hidden = false
      this.statusTarget.textContent = ""
    } catch {
      this.unavailable()
    }
  }

  setupVenmo(sdk) {
    try {
      this.venmoSession = sdk.createVenmoOneTimePaymentSession({
        onApprove: async data => {
          try {
            await this.capture(data.orderId)
            window.location.assign(this.destination || this.returnValue)
          } catch {
            this.failed("Venmo")
          }
        },
        onCancel: () => this.reset(),
        onError: () => this.failed("Venmo")
      })
      this.venmoTarget.hidden = false
    } catch {
      // Keep card checkout available if the optional session cannot start.
      this.venmoTarget.hidden = true
    }
  }

  setBusy(value, method) {
    this.busy = value
    if (this.hasWalletTarget) this.walletTarget.inert = value
    if (this.hasVenmoTarget) this.venmoTarget.inert = value
    if (this.hasSubmitTarget) this.submitTarget.disabled = value
    if (this.hasButtonTarget) this.buttonTarget.inert = value && method === "Venmo"
  }

  unavailable() {
    if (this.venmoSession) {
      this.statusTarget.textContent = "Card checkout is unavailable. You can still pay with Venmo."
      return
    }
    this.statusTarget.textContent = this.hasWalletTarget
      ? "Card checkout is unavailable. You can still pay with PayPal."
      : "Card checkout is unavailable. Please try again later or contact the club."
  }

  mountFields(sdk) {
    this.fields = sdk.createCardFieldsOneTimePaymentSession()
    const placeholders = { name: "Full name", number: "Card number", expiry: "MM/YY", cvv: "CVC" }
    for (const container of this.fieldTargets) {
      const type = container.dataset.type
      container.replaceChildren(this.fields.createCardFieldsComponent({
        type, placeholder: placeholders[type],
        style: {
          input: { fontSize: "16px", color: "#20332f", border: "1px solid #60776e", borderRadius: "5px" },
          ".invalid": { border: "2px solid #9b211e" }
        }
      }))
    }
    this.advancedTarget.hidden = false
  }

  async submit() {
    if (this.busy) return
    this.setBusy(true)
    this.statusTarget.textContent = "Checking your card…"
    try {
      const { state, data } = await this.fields.submit(this.orderValue)
      if (state === "succeeded") {
        await this.capture(data.orderId)
        window.location.assign(this.destination || this.returnValue)
        return
      }
      this.statusTarget.textContent = state === "canceled"
        ? "Card verification canceled. You can try again."
        : "Check your card details and try again."
    } catch {
      this.statusTarget.textContent = "Card checkout couldn’t finish. Check your payment status before retrying."
    } finally {
      if (!this.approved) this.setBusy(false)
    }
  }

  loadSdk() {
    if (window.paypal?.createInstance) return

    return new Promise((resolve, reject) => {
      const script = document.createElement("script")
      const host = this.sandboxValue ? "www.sandbox.paypal.com" : "www.paypal.com"
      script.src = `https://${host}/web-sdk/v6/core`
      script.onload = resolve
      script.onerror = reject
      document.head.append(script)
    })
  }

  pay() {
    return this.startSession(this.session, "Card", { targetElement: this.buttonTarget })
  }

  payVenmo() {
    return this.startSession(this.venmoSession, "Venmo")
  }

  async startSession(session, method, options = {}) {
    if (!session || this.busy) return
    this.setBusy(true, method)
    this.statusTarget.textContent = ""
    try {
      await session.start(
        { presentationMode: "auto", ...options },
        Promise.resolve({ orderId: this.orderValue })
      )
    } catch {
      this.failed(method)
    }
  }

  async capture(orderId) {
    if (orderId !== this.orderValue) throw new Error("Unexpected order")
    this.approved = true
    this.statusTarget.textContent = "Confirming your payment…"
    try {
      const response = await fetch(this.captureValue, {
        method: "POST",
        headers: {
          "Accept": "application/json",
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content
        }
      })
      if (!response.ok) throw new Error("Payment confirmation unavailable")
      this.destination = (await response.json()).location
    } catch {
      window.location.assign(this.returnValue)
    }
  }

  reset() {
    if (this.approved) return window.location.assign(this.returnValue)
    this.setBusy(false)
    if (this.hasButtonTarget) this.buttonTarget.disabled = false
  }

  failed(method = "Card") {
    this.reset()
    this.statusTarget.textContent = method + " checkout couldn’t finish. Please try again."
  }
}

import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["recipient", "amount", "description", "feedback"]

  positionTip({ currentTarget }) {
    const tip = currentTarget.querySelector("[role=tooltip]")
    if (getComputedStyle(tip).position === "static") return

    const { top, bottom } = currentTarget.getBoundingClientRect()
    tip.classList.toggle("below-action", top < tip.offsetHeight + 8 && innerHeight - bottom > top)
  }

  // Keep payment details out of link attributes, prefetches and outbound link analytics.
  openVenmo(event) {
    return this.openProvider(event, "Venmo")
  }

  openPayPal(event) {
    return this.openProvider(event, "PayPal")
  }

  async openProvider(event, provider) {
    const button = event.currentTarget
    if (!event.isTrusted || event.defaultPrevented || button.hasAttribute("aria-busy")) return

    button.setAttribute("aria-busy", "true")
    const feedback = this.feedbackTarget
    const fallback = this.hasRecipientTarget
      ? `If ${provider} didn’t open, allow pop-ups or copy the ${this.hasDescriptionTarget && provider === "Venmo" ? "recipient, amount, and description" : "recipient and amount"}.`
      : `If ${provider} didn’t open, allow pop-ups and try again.`
    feedback.textContent = ""
    try {
      const response = await fetch(button.dataset.url, {
        mode: "same-origin", redirect: "error", cache: "no-store", referrerPolicy: "no-referrer",
        headers: { Accept: "application/json", "X-Reimbursement-Version": button.dataset.version }
      })
      if (!response.ok) {
        feedback.textContent = `${provider} is unavailable for this request. Refresh this page and check the details.`
        return
      }
      const details = await response.json()
      if (!button.isConnected) return
      if (provider === "PayPal") {
        if (details.legacyPaypal === true) {
          window.open("https://www.paypal.com/", "_blank", "noopener,noreferrer")
          feedback.textContent = fallback
          return
        }
        const { recipient, amount } = details
        if (!/^[a-zA-Z0-9]{1,20}$/.test(recipient || "") || !/^\d+\.\d{2}$/.test(amount)) throw new Error()
        window.open(`https://www.paypal.com/paypalme/${recipient}/${amount}USD`, "_blank", "noopener,noreferrer")
        feedback.textContent = fallback
        return
      }
      this.openPaymentPage(details)
      if (this.hasRecipientTarget) feedback.textContent = fallback
    } catch {
      feedback.textContent = `Couldn’t open ${provider}. Check your connection and try again.`
    } finally {
      button.removeAttribute("aria-busy")
    }
  }

  openPaymentPage({ recipient, amount, note }) {
    const url = new URL("https://account.venmo.com/pay")
    if (note && recipient && amount) {
      url.searchParams.set("recipients", recipient)
      url.searchParams.set("amount", amount)
      url.searchParams.set("note", note)
    }
    // URLSearchParams escapes literal plus signs as %2B. Use %20 for spaces in Venmo's web form.
    window.open(url.href.replaceAll("+", "%20"), "_blank", "noopener,noreferrer")
  }

  copyRecipient() {
    this.copy(this.recipientTarget, "Recipient")
  }

  copyAmount() {
    this.copy(this.amountTarget, "Amount")
  }

  copyDescription() {
    this.copy(this.descriptionTarget, "Description")
  }

  async copy(source, label) {
    const feedback = this.feedbackTarget
    feedback.textContent = ""
    try {
      await navigator.clipboard.writeText(source.textContent.trim())
      feedback.textContent = `${label} copied.`
    } catch {
      if (!source.isConnected) return
      feedback.textContent = `Copy failed. Select the ${label.toLowerCase()} and copy it manually.`
      window.getSelection()?.selectAllChildren(source)
    }
  }
}

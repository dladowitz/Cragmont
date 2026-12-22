import { Controller } from "@hotwired/stimulus"
import { reachedWaiverEnd } from "controllers/waiver_scroll"

export default class extends Controller {
  static values = {
    availableParticipantCapacity: Number,
    directSignupIntent: String,
    existingAdultGuestCount: Number,
    existingAdultNames: Array,
    existingCountedMinorCount: Number,
    existingCountedMinorNames: Array,
    existingMinorLineItems: Array,
    extraNightFeeCents: Number,
    firstTwoNightsFeeCents: Number,
    freeSubmitText: String,
    minorExtraNightFeeCents: Number,
    minorFeeCents: Number,
    nextSubmitText: String,
    paySubmitText: String,
    primaryParticipantName: String,
    processingFeeBasisPoints: Number,
    processingFeeFixedCents: Number,
    currentWaiverAvailable: Boolean,
    showCapacityWarning: Boolean,
    uncountedMinorAgeLimit: Number,
    waitlistIntent: String,
    waitlistSkipsWaiver: { type: Boolean, default: true },
    waitlistSubmitText: String
  }

  static targets = [
    "acknowledgementInput", "release", "waiverError",
    "arrivalDate",
    "capacityWarning",
    "canvas",
    "checkInStep",
    "checkoutDate",
    "feeFields",
    "guestFields",
    "guestToggle",
    "input",
    "intent",
    "intro",
    "minorFields",
    "minorToggle",
    "paymentLineItems",
    "paymentSummary",
    "displayedTotal", "feeBreakdown", "subtotalRow", "subtotal", "processingFee",
    "signingNote",
    "signatureActions",
    "signupStep",
    "signupStepSubmit",
    "submit",
    "waiver",
    "scrollNotice",
    "waiverStep"
  ]

  connect() {
    this.canvasContext = this.canvasTarget.getContext("2d")
    this.drawing = false
    this.signed = false
    this.waiverRead = false
    this.boundStart = this.start.bind(this)
    this.boundDraw = this.draw.bind(this)
    this.boundStop = this.stop.bind(this)
    this.boundResize = () => {
      this.resize()
      this.checkWaiverScroll()
    }
    this.canvasTarget.addEventListener("mousedown", this.boundStart)
    this.canvasTarget.addEventListener("mousemove", this.boundDraw)
    window.addEventListener("mouseup", this.boundStop)
    this.canvasTarget.addEventListener("touchstart", this.boundStart, { passive: false })
    this.canvasTarget.addEventListener("touchmove", this.boundDraw, { passive: false })
    window.addEventListener("touchend", this.boundStop)
    window.addEventListener("touchcancel", this.boundStop)
    this.resize()
    this.clear()
    this.togglePartyFields()
    this.updateCapacityWarning()
    this.updatePaymentSummary()
    this.updateSignupStepAvailability()
    this.checkWaiverScroll()
    window.addEventListener("resize", this.boundResize)
  }

  disconnect() {
    this.canvasTarget.removeEventListener("mousedown", this.boundStart)
    this.canvasTarget.removeEventListener("mousemove", this.boundDraw)
    window.removeEventListener("mouseup", this.boundStop)
    this.canvasTarget.removeEventListener("touchstart", this.boundStart)
    this.canvasTarget.removeEventListener("touchmove", this.boundDraw)
    window.removeEventListener("touchend", this.boundStop)
    window.removeEventListener("touchcancel", this.boundStop)
    window.removeEventListener("resize", this.boundResize)
  }

  resize() {
    const ratio = window.devicePixelRatio || 1
    const rect = this.canvasTarget.getBoundingClientRect()
    const width = rect.width || this.canvasTarget.width
    const height = rect.height || this.canvasTarget.height

    if (this.canvasWidth === width && this.canvasHeight === height && this.ratio === ratio) return

    this.canvasWidth = width
    this.canvasHeight = height
    this.ratio = ratio
    this.canvasTarget.width = width * ratio
    this.canvasTarget.height = height * ratio
    this.canvasContext.setTransform(ratio, 0, 0, ratio, 0, 0)
    this.canvasContext.lineCap = "round"
    this.canvasContext.lineJoin = "round"
    this.canvasContext.lineWidth = 3
    this.canvasContext.strokeStyle = "#1f2933"
    this.canvasContext.fillStyle = "#1f2933"

    if (this.signed) {
      this.signed = false
      this.update()
    }
  }

  start(event) {
    this.checkWaiverScroll()
    if (!this.waiverRead) return
    if (event.button !== undefined && event.button !== 0) return

    event.preventDefault()
    this.resize()
    this.drawing = true
    this.canvasContext.beginPath()
    const [x, y] = this.point(event)
    this.canvasContext.arc(x, y, this.canvasContext.lineWidth / 2, 0, Math.PI * 2)
    this.canvasContext.fill()
    this.canvasContext.beginPath()
    this.canvasContext.moveTo(x, y)
    this.signed = true
    this.update()
  }

  draw(event) {
    this.checkWaiverScroll()
    if (!this.waiverRead || !this.drawing) return

    event.preventDefault()
    this.canvasContext.lineTo(...this.point(event))
    this.canvasContext.stroke()
    this.signed = true
    this.update()
  }

  stop(event) {
    if (!this.drawing) return

    event.preventDefault()
    this.drawing = false
    this.update()
  }

  clear() {
    this.canvasContext.clearRect(0, 0, this.canvasTarget.width, this.canvasTarget.height)
    this.signed = false
    this.update()
  }

  continueSignup() {
    if (this.noneClimbingAbilitySelected()) return

    this.updateCapacityWarning()
    if (this.waitlistFallbackActive() && this.waitlistSkipsWaiverValue) {
      this.prepareWaitlistFallback()
      this.element.requestSubmit()
      return
    }

    this.showAcknowledgement()
  }

  toggleExclusiveClimbingAbility(event) {
    const checkbox = event.currentTarget
    const group = checkbox.closest("[data-climbing-ability-group]")
    if (!group) {
      this.updateSignupStepAvailability()
      return
    }

    if (checkbox.checked) {
      const checkboxes = Array.from(group.querySelectorAll("input[type='checkbox']"))
      if (checkbox.value === "none") {
        checkboxes.forEach((input) => {
          if (input !== checkbox) input.checked = false
        })
      } else {
        const noneCheckbox = checkboxes.find((input) => input.value === "none")
        if (noneCheckbox) noneCheckbox.checked = false
      }
    }
    this.updateSignupStepAvailability()
  }

  updateSignupStepAvailability() {
    if (!this.hasSignupStepSubmitTarget) return

    this.signupStepSubmitTarget.disabled = this.noneClimbingAbilitySelected()
  }

  noneClimbingAbilitySelected() {
    const noneCheckbox = this.element.querySelector("[data-climbing-ability-group] input[type='checkbox'][value='none']")
    return Boolean(noneCheckbox?.checked)
  }

  showAcknowledgement() {
    if (this.waitlistFallbackActive()) {
      this.prepareWaitlistFallback()
    } else {
      this.prepareDirectSignup()
    }
    this.checkAttendanceDates()
    if (!this.element.reportValidity()) return

    if (this.minorSignupSelected() && !this.requiredFieldsComplete(this.minorFieldsTarget, "requiredForMinor")) {
      this.element.reportValidity()
      return
    }

    if (this.guestSignupSelected() && !this.requiredFieldsComplete(this.guestFieldsTarget, "requiredForGuest")) {
      this.element.reportValidity()
      return
    }

    this.showAttendanceSummary()
    if (this.hasCheckInStepTarget) {
      this.signupStepTarget.hidden = true
      this.checkInStepTarget.hidden = false
      this.scrollModalToTop()
      return
    }

    this.continueAfterCheckInAgreement()
  }

  showAttendanceSummary() {
    const modal = this.element.closest(".signup-modal-content")
    const prompt = modal?.querySelector("[data-attendance-prompt]")
    if (!prompt || !this.hasArrivalDateTarget || !this.hasCheckoutDateTarget) return

    const format = new Intl.DateTimeFormat("en-US", {
      month: "long", day: "2-digit", year: "numeric", timeZone: "UTC"
    })
    const arrival = this.dateFromInput(this.arrivalDateTarget.value)
    const checkout = this.dateFromInput(this.checkoutDateTarget.value)
    if (arrival === null || checkout === null) return

    prompt.hidden = true
    modal.querySelector("[data-attendance-dates]").textContent = `Attending ${format.format(arrival)} to ${format.format(checkout)}`
  }

  acceptCheckInAgreement() {
    this.checkInStepTarget.hidden = true
    this.continueAfterCheckInAgreement()
  }

  async continueAfterCheckInAgreement() {
    if (this.loadingWaiver) return
    this.loadingWaiver = true
    this.element.setAttribute("aria-busy", "true")
    try {
      // A trip page may have been open across a publication or reset.
      const response = await fetch(this.introTarget.dataset.url, { cache: "no-store", redirect: "error" })
      if (!response.ok) throw new Error()
      const { acknowledgement, release, current } = await response.json()
      this.currentWaiverAvailableValue = current
      this.introTarget.innerHTML = acknowledgement
      this.releaseTarget.innerHTML = release
    } catch {
      this.waiverErrorTarget.textContent = "The waiver could not load. Reopen the trip and try again."
      this.introTarget.hidden = false
      this.signupStepTarget.hidden = true
      this.introTarget.querySelector('[data-action="signature#showWaiver"]').disabled = true
      this.introTarget.querySelector(".waiver-intro-copy").hidden = true
      this.signingNoteTarget.hidden = true
      return
    } finally {
      this.loadingWaiver = false
      this.element.removeAttribute("aria-busy")
    }
    if (!this.waiverRequiredForCurrentSelection()) {
      this.element.requestSubmit()
      return
    }

    this.signupStepTarget.hidden = true
    this.introTarget.hidden = false
    this.scrollModalToTop()
  }

  scrollModalToTop() {
    const modalContent = this.element.closest(".signup-modal-content")
    if (modalContent) modalContent.scrollTop = 0
  }

  checkAttendanceDates() {
    if (!this.hasArrivalDateTarget || !this.hasCheckoutDateTarget) return true

    this.checkoutDateTarget.setCustomValidity("")
    if (!this.arrivalDateTarget.value || !this.checkoutDateTarget.value) return true
    if (this.arrivalDateTarget.value < this.checkoutDateTarget.value) return true

    this.checkoutDateTarget.setCustomValidity("Checkout date must be after the arrival date.")
    return false
  }

  showDatePicker(event) {
    const input = event.currentTarget
    if (typeof input.showPicker !== "function") return

    try {
      input.showPicker()
    } catch (_error) {
      input.focus()
    }
  }

  showWaiver() {
    this.acknowledgementInputTarget.value ||= new Date().toISOString()
    this.introTarget.hidden = true
    this.signatureActionsTarget.prepend(this.signingNoteTarget)
    this.waiverStepTarget.hidden = false
    this.scrollModalToTop()
    this.waiverTarget.focus({ preventScroll: true })
    this.resize()
    this.checkWaiverScroll()
  }

  checkWaiverScroll() {
    if (this.waiverRead) return

    this.waiverRead = reachedWaiverEnd(this.waiverTarget, this.canvasTarget, this.scrollNoticeTarget)
    this.update()
  }

  update() {
    this.inputTarget.value = this.signed ? this.canvasTarget.toDataURL("image/png") : ""
    this.submitTarget.disabled = !this.waiverRead || !this.signed
  }

  togglePartyFields() {
    this.toggleFieldGroup(this.hasMinorFieldsTarget ? this.minorFieldsTarget : null, this.minorSignupSelected(), "requiredForMinor")
    this.toggleFieldGroup(this.hasGuestFieldsTarget ? this.guestFieldsTarget : null, this.guestSignupSelected(), "requiredForGuest")
    this.updateCapacityWarning()
    this.updatePaymentSummary()
  }

  minorSignupSelected() {
    if (!this.hasMinorToggleTarget) return false

    return this.minorToggleTarget.checked
  }

  guestSignupSelected() {
    if (!this.hasGuestToggleTarget) return false

    return this.guestToggleTarget.checked
  }

  toggleFieldGroup(group, selected, requiredDatasetKey) {
    if (!group) return

    group.hidden = !selected
    const rows = Array.from(group.querySelectorAll("[data-party-row]"))

    rows.forEach((row, index) => {
      if (!selected) {
        row.hidden = index !== 0
        row.dataset.partyRowVisible = index === 0 ? "true" : "false"
      } else if (index === 0) {
        row.hidden = false
        row.dataset.partyRowVisible = "true"
      }

      const rowActive = selected && !row.hidden
      row.querySelectorAll("input").forEach((input) => {
        input.disabled = !rowActive
        input.required = rowActive && input.dataset[requiredDatasetKey] === "true"
        if (!rowActive && input.type !== "checkbox" && input.type !== "radio") input.value = ""
      })
    })

    this.updateAddButton(group, selected)
    this.updateCapacityWarning()
    this.updatePaymentSummary()
  }

  requiredFieldsComplete(group, requiredDatasetKey) {
    if (!group) return true

    return Array.from(group.querySelectorAll(`[data-${this.kebabCase(requiredDatasetKey)}='true']`))
      .every((input) => input.checkValidity())
  }

  revealPartyRow(event) {
    const group = event.currentTarget.closest("[data-party-fields]")
    if (!group) return

    const hiddenRow = Array.from(group.querySelectorAll("[data-party-row]"))
      .find((row) => row.hidden)
    if (!hiddenRow) return

    hiddenRow.hidden = false
    hiddenRow.dataset.partyRowVisible = "true"
    this.toggleFieldGroup(group, true, group.dataset.requiredDatasetKey)
    this.updateCapacityWarning()
    this.updatePaymentSummary()
  }

  removePartyRow(event) {
    const row = event.currentTarget.closest("[data-party-row]")
    const group = event.currentTarget.closest("[data-party-fields]")
    if (!row || !group) return

    const visibleRows = Array.from(group.querySelectorAll("[data-party-row]"))
      .filter((partyRow) => !partyRow.hidden)
    const firstRow = visibleRows[0]
    const removingOnlyVisibleRow = visibleRows.length === 1

    if (row === firstRow && removingOnlyVisibleRow) {
      this.setGroupToggle(group, false)
      this.toggleFieldGroup(group, false, group.dataset.requiredDatasetKey)
      this.updateCapacityWarning()
      this.updatePaymentSummary()
      return
    }

    if (row === firstRow) {
      this.copyRowValues(visibleRows[1], firstRow)
      this.clearRow(visibleRows[1])
      visibleRows[1].hidden = true
      visibleRows[1].dataset.partyRowVisible = "false"
    } else {
      this.clearRow(row)
      row.hidden = true
      row.dataset.partyRowVisible = "false"
    }

    this.toggleFieldGroup(group, true, group.dataset.requiredDatasetKey)
    this.updateCapacityWarning()
    this.updatePaymentSummary()
  }

  updateAddButton(group, selected) {
    const addButton = group.querySelector("[data-add-party-row]")
    if (!addButton) return

    const rows = Array.from(group.querySelectorAll("[data-party-row]"))
    addButton.hidden = !selected || rows.every((row) => !row.hidden)
  }

  setGroupToggle(group, checked) {
    if (group.dataset.partyFields === "guest" && this.hasGuestToggleTarget) {
      this.guestToggleTarget.checked = checked
    } else if (group.dataset.partyFields === "minor" && this.hasMinorToggleTarget) {
      this.minorToggleTarget.checked = checked
    }
  }

  copyRowValues(sourceRow, targetRow) {
    const sourceInputs = Array.from(sourceRow.querySelectorAll("input"))
    const targetInputs = Array.from(targetRow.querySelectorAll("input"))

    targetInputs.forEach((input, index) => {
      input.value = sourceInputs[index]?.value || ""
    })
  }

  clearRow(row) {
    row.querySelectorAll("input").forEach((input) => {
      input.value = ""
    })
  }

  updateCapacityWarning() {
    if (this.hasCapacityWarningTarget && this.showCapacityWarningValue) {
      this.capacityWarningTarget.hidden = !this.waitlistFallbackActive()
    }

    this.updateWaitlistFallbackControls()
  }

  updateWaitlistFallbackControls() {
    if (this.waitlistFallbackActive()) {
      this.prepareWaitlistFallback()
    } else {
      this.prepareDirectSignup()
    }
  }

  prepareWaitlistFallback() {
    if (this.hasFeeFieldsTarget) this.feeFieldsTarget.hidden = true
    if (this.hasSignupStepSubmitTarget) this.signupStepSubmitTarget.textContent = this.waitlistSubmitTextValue
    if (this.hasSubmitTarget) this.submitTarget.textContent = this.waitlistSubmitTextValue
    if (this.hasIntentTarget) this.intentTarget.value = this.waitlistIntentValue
    this.toggleAttendanceDateRequirements(false)
  }

  prepareDirectSignup() {
    if (this.hasFeeFieldsTarget) this.feeFieldsTarget.hidden = false
    if (this.hasSignupStepSubmitTarget) this.signupStepSubmitTarget.textContent = this.signupStepSubmitText()
    if (this.hasIntentTarget) this.intentTarget.value = this.directSignupIntentValue
    this.toggleAttendanceDateRequirements(true)
  }

  waitlistFallbackActive() {
    return this.showCapacityWarningValue && this.partyCapacityCount() > this.availableParticipantCapacityValue
  }

  toggleAttendanceDateRequirements(required) {
    if (this.hasArrivalDateTarget) this.arrivalDateTarget.required = required
    if (this.hasCheckoutDateTarget) {
      this.checkoutDateTarget.required = required
      if (!required) this.checkoutDateTarget.setCustomValidity("")
    }
  }

  updatePaymentSummary() {
    const subtotal = this.paymentSubtotalCents()
    const fee = this.processingFeeCents(subtotal)
    const amountCents = subtotal === null ? null : subtotal + fee
    if (this.hasDisplayedTotalTarget) this.displayedTotalTarget.value = amountCents ?? ""
    if (this.hasFeeBreakdownTarget) {
      this.feeBreakdownTarget.hidden = subtotal === 0
      this.subtotalRowTarget.hidden = subtotal === null
      this.subtotalTarget.textContent = subtotal === null ? "" : this.formatCurrency(subtotal)
      if (this.hasProcessingFeeTarget) {
        this.processingFeeTarget.textContent = subtotal === null ? "" : this.formatCurrency(fee)
      }
    }
    const paymentRequired = amountCents === null ? this.feeConfigured() : amountCents > 0

    this.renderPaymentLineItems()

    if (this.hasSubmitTarget) {
      this.submitTarget.textContent = paymentRequired ? this.paySubmitTextValue : this.freeSubmitTextValue
    }

    if (this.hasSignupStepSubmitTarget && !this.waitlistFallbackActive()) {
      this.signupStepSubmitTarget.textContent = this.signupStepSubmitText()
    }

    if (!this.hasPaymentSummaryTarget) return

    if (amountCents === null) {
      this.paymentSummaryTarget.textContent = this.feeConfigured() ? "Choose dates to see payment amount." : "No payment due with current trip fees."
    } else if (amountCents > 0) {
      this.paymentSummaryTarget.textContent = `Total: ${this.formatCurrency(amountCents)}`
    } else {
      this.paymentSummaryTarget.textContent = "No payment due for these dates."
    }
  }

  processingFeeCents(subtotal) {
    if (!subtotal) return 0
    const total = (subtotal + this.processingFeeFixedCentsValue) * 10000 / (10000 - this.processingFeeBasisPointsValue)
    return Math.round(total) - subtotal
  }

  paymentSubtotalCents() {
    const nightCount = this.nightCount()
    if (nightCount === null) return null

    return this.paymentLineItems(nightCount).reduce((total, item) => total + item.amountCents, 0)
  }

  renderPaymentLineItems() {
    if (!this.hasPaymentLineItemsTarget) return

    const nightCount = this.nightCount()
    this.paymentLineItemsTarget.replaceChildren()

    if (nightCount === null) {
      this.paymentLineItemsTarget.hidden = true
      return
    }

    this.paymentLineItems(nightCount).forEach((item) => {
      const itemWrapper = document.createElement("div")
      const itemLabel = document.createElement("div")
      const detailWrapper = document.createElement("div")

      itemWrapper.className = "payment-line-item"
      itemLabel.className = "payment-line-item-label"
      detailWrapper.className = "payment-line-item-details"
      itemLabel.textContent = item.label

      item.details.forEach((detail) => {
        const detailRow = document.createElement("div")
        const detailLabel = document.createElement("span")
        const detailAmount = document.createElement("strong")

        detailRow.className = "payment-line-detail"
        detailLabel.textContent = detail.label
        detailAmount.textContent = detail.amountText || this.formatCurrency(detail.amountCents || 0)

        detailRow.append(detailLabel, detailAmount)
        detailWrapper.append(detailRow)
      })

      itemWrapper.append(itemLabel, detailWrapper)
      this.paymentLineItemsTarget.append(itemWrapper)
    })

    this.paymentLineItemsTarget.hidden = this.paymentLineItemsTarget.children.length === 0
  }

  paymentLineItems(nightCount) {
    return [
      ...this.adultPaymentLineItems(nightCount),
      ...this.minorPaymentLineItems(nightCount)
    ]
  }

  adultPaymentLineItems(nightCount) {
    const details = this.adultPaymentDetails(nightCount)
    const primaryLabel = this.hasPrimaryParticipantNameValue && this.primaryParticipantNameValue ? this.primaryParticipantNameValue : "You"
    const items = [this.paymentLineItem(primaryLabel, details)]
    const visibleAdultNames = this.visibleAdultRows().map((row) => this.personNameFromRow(row))
    const adultLabels = [
      ...this.existingAdultNamesValue,
      ...visibleAdultNames
    ]
    const additionalAdultCount = Math.max(this.existingAdultGuestCountValue + this.visibleAdultCount(), adultLabels.length)

    for (let index = 0; index < additionalAdultCount; index += 1) {
      items.push(this.paymentLineItem(adultLabels[index] || `Adult ${index + 2}`, details))
    }

    return items
  }

  minorPaymentLineItems(nightCount) {
    const items = []

    this.existingMinorLineItemsValue.forEach((minor) => {
      const age = Number.parseInt(minor.age, 10)
      const label = this.minorPaymentLabel(minor.name, age, `Minor ${items.length + 1}`)
      const details = Number.isInteger(age) && age < this.uncountedMinorAgeLimitValue ? this.freeMinorPaymentDetails(nightCount) : this.countedMinorPaymentDetails(nightCount)

      items.push(this.paymentLineItem(label, details))
    })

    this.visibleMinorRows().forEach((row) => {
      const age = this.minorAge(row)
      const name = this.personNameFromRow(row)
      const fallbackLabel = `Minor ${items.length + 1}`
      const label = this.minorPaymentLabel(name, age, fallbackLabel)

      if (!Number.isInteger(age)) {
        items.push(this.paymentLineItem(label, [{ label: "Age required", amountCents: 0, amountText: "Enter age" }]))
      } else if (age < this.uncountedMinorAgeLimitValue) {
        items.push(this.paymentLineItem(label, this.freeMinorPaymentDetails(nightCount)))
      } else {
        items.push(this.paymentLineItem(label, this.countedMinorPaymentDetails(nightCount)))
      }
    })

    return items
  }

  paymentLineItem(label, details) {
    return {
      label,
      details,
      amountCents: details.reduce((total, detail) => total + (detail.amountCents || 0), 0)
    }
  }

  adultPaymentDetails(nightCount) {
    return this.paymentDetails(
      this.firstTwoNightsFeeCentsValue,
      this.extraNightFeeCentsValue,
      nightCount
    )
  }

  countedMinorPaymentDetails(nightCount) {
    return this.paymentDetails(
      this.minorFeeCentsValue,
      this.minorExtraNightFeeCentsValue,
      nightCount
    )
  }

  freeMinorPaymentDetails(nightCount) {
    const details = [{ label: "First 2 nights", amountCents: 0, amountText: "$0.00" }]
    const extraNights = this.extraNightCount(nightCount)

    if (extraNights > 0) {
      details.push({ label: this.additionalNightLabel(extraNights, 0), amountCents: 0, amountText: "$0.00" })
    }

    return details
  }

  paymentDetails(firstTwoNightsFeeCents, extraNightFeeCents, nightCount) {
    const details = [{ label: "First 2 nights", amountCents: firstTwoNightsFeeCents }]
    const extraNights = this.extraNightCount(nightCount)

    if (extraNights > 0) {
      details.push({
        label: this.additionalNightLabel(extraNights, extraNightFeeCents),
        amountCents: extraNights * extraNightFeeCents
      })
    }

    return details
  }

  additionalNightLabel(extraNights, extraNightFeeCents) {
    const nightLabel = extraNights === 1 ? "night" : "nights"

    return `Additional ${nightLabel} (${extraNights} x ${this.formatCurrency(extraNightFeeCents)})`
  }

  adultUnitAmountCents(nightCount) {
    return this.firstTwoNightsFeeCentsValue + (this.extraNightFeeCentsValue * this.extraNightCount(nightCount))
  }

  countedMinorUnitAmountCents(nightCount) {
    return this.minorFeeCentsValue + (this.minorExtraNightFeeCentsValue * this.extraNightCount(nightCount))
  }

  extraNightCount(nightCount) {
    return Math.max(nightCount - 2, 0)
  }

  nightCount() {
    if (!this.hasArrivalDateTarget || !this.hasCheckoutDateTarget) return null
    if (!this.arrivalDateTarget.value || !this.checkoutDateTarget.value) return null

    const arrivalDate = this.dateFromInput(this.arrivalDateTarget.value)
    const checkoutDate = this.dateFromInput(this.checkoutDateTarget.value)
    if (!arrivalDate || !checkoutDate || checkoutDate <= arrivalDate) return null

    return Math.round((checkoutDate - arrivalDate) / 86400000)
  }

  dateFromInput(value) {
    const timestamp = Date.parse(`${value}T00:00:00Z`)
    if (Number.isNaN(timestamp)) return null

    return timestamp
  }

  feeConfigured() {
    return this.firstTwoNightsFeeCentsValue > 0 || this.extraNightFeeCentsValue > 0 || this.minorFeeCentsValue > 0 || this.minorExtraNightFeeCentsValue > 0
  }

  waiverRequiredForCurrentSelection() {
    return !this.currentWaiverAvailableValue || this.minorSignupSelected() || this.existingMinorLineItemsValue.length > 0
  }

  signupStepSubmitText() {
    if (this.hasCheckInStepTarget || this.waiverRequiredForCurrentSelection()) return this.nextSubmitTextValue

    const amountCents = this.paymentSubtotalCents()
    const paymentRequired = amountCents === null ? this.feeConfigured() : amountCents > 0

    return paymentRequired ? this.paySubmitTextValue : this.freeSubmitTextValue
  }

  formatCurrency(cents) {
    return new Intl.NumberFormat("en-US", {
      style: "currency",
      currency: "USD"
    }).format(cents / 100)
  }

  partyCapacityCount() {
    return 1 + this.visibleAdultCount() + this.capacityCountedMinorCount()
  }

  visibleAdultCount() {
    return this.visibleAdultRows().length
  }

  visibleAdultRows() {
    if (!this.hasGuestFieldsTarget || this.guestFieldsTarget.hidden) return []

    return Array.from(this.guestFieldsTarget.querySelectorAll("[data-party-row]"))
      .filter((row) => !row.hidden)
  }

  capacityCountedMinorCount() {
    return this.visibleMinorRows()
      .filter((row) => {
        const age = this.minorAge(row)

        return Number.isInteger(age) && age >= this.uncountedMinorAgeLimitValue
      }).length
  }

  visibleMinorRows() {
    if (!this.hasMinorFieldsTarget || this.minorFieldsTarget.hidden) return []

    return Array.from(this.minorFieldsTarget.querySelectorAll("[data-party-row]"))
      .filter((row) => !row.hidden)
  }

  minorAge(row) {
    const age = Number.parseInt(row.querySelector("input[type='number']")?.value || "", 10)

    return Number.isInteger(age) ? age : null
  }

  minorPaymentLabel(name, age, fallbackLabel) {
    const label = name || fallbackLabel
    if (!Number.isInteger(age)) return label

    const ageGroup = age < this.uncountedMinorAgeLimitValue ? "under" : "over"
    return `${label} (${ageGroup} ${this.uncountedMinorAgeLimitValue})`
  }

  personNameFromRow(row) {
    const textInputs = Array.from(row.querySelectorAll("input[type='text']"))
    const name = textInputs
      .slice(0, 2)
      .map((input) => input.value.trim())
      .filter(Boolean)
      .join(" ")

    return name
  }

  kebabCase(value) {
    return value.replace(/[A-Z]/g, (character) => `-${character.toLowerCase()}`)
  }

  point(event) {
    const rect = this.canvasTarget.getBoundingClientRect()
    const pointer = event.touches?.[0] || event

    return [
      pointer.clientX - rect.left,
      pointer.clientY - rect.top
    ]
  }
}

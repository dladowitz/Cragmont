import { Controller } from "@hotwired/stimulus"

const period = 30_000
const windowMs = 30 * 60_000
const scopes = {
  pss_swap: "Linux · Proportional resident and swapped memory (PSS + SwapPss) for the serving web process and its visible descendants. Shared pages are divided among processes.",
  pss: "Linux · Proportional resident memory (PSS) for the serving web process and visible descendants. Swap is unavailable and excluded throughout this sample.",
  linux_rss: "Linux · Proportional memory is unavailable. Only the serving web process’s resident size (RSS) is shown. Shared pages are included and swap is excluded.",
  mac_rss: "macOS · Only the serving web process’s resident size (RSS) is available. This includes shared pages and excludes swap and other processes."
}

function median(values) {
  if (!values.length) return null
  const sorted = values.sort((a, b) => a - b)
  const middle = Math.floor(sorted.length / 2)
  return (sorted[middle] + sorted[Math.ceil(sorted.length / 2) - 1]) / 2
}

const mb = value => value == null ? "—" : (value / 1024).toFixed(1) + " MB"
const share = value => value == null ? "—" : value.toFixed(1) + "%"

export default class extends Controller {
  static targets = ["enable", "disable", "recordingId", "status", "scope", "total", "typical", "count", "row", "ranking", "history", "readings", "picker"]
  static values = { url: String, saved: Boolean }

  connect() {
    this.samples = []
    this.resize = new ResizeObserver(() => this.placeLabels())
    this.resize.observe(this.historyTarget)
    this.ended = false
    if (this.savedValue) return this.poll()
    this.sync()
  }

  disconnect() {
    this.resize.disconnect()
    this.stop()
  }

  sync() {
    if (this.ended || this.savedValue) return
    if (document.hidden) return this.stop()
    if (this.timer != null) return
    // Only read persisted samples. No browser event starts or stops collection.
    this.poll()
    this.timer = setInterval(() => this.poll(), period)
  }

  stop() {
    clearInterval(this.timer)
    this.timer = null
    this.request?.abort()
    this.request = null
  }

  async poll() {
    if (this.request || this.ended || (!this.savedValue && document.hidden)) return
    const request = this.request = new AbortController()
    const timeout = setTimeout(() => request.abort(), 10_000)
    try {
      const response = await fetch(this.urlValue, {
        headers: { Accept: "application/json" }, cache: "no-store", signal: request.signal
      })
      if (this.request !== request) return
      if (response.redirected || [401, 403].includes(response.status)) {
        this.ended = true
        if (this.hasEnableTarget) this.enableTarget.hidden = this.disableTarget.hidden = true
        this.stop()
        this.samples = []
        this.render(null, Date.now())
        this.scopeTarget.textContent = ""
        this.statusTarget.textContent = "Access ended. Sign in again to resume."
        return
      }
      if (!response.ok) throw new Error()
      const data = await response.json()
      if (this.request !== request) return
      if (this.savedValue) this.loadRecording(data)
      else this.loadLive(data)
    } catch {
      if (this.request !== request) return
      this.statusTarget.textContent = this.savedValue ? "Recording unavailable. Refresh to try again." : "Sample unavailable. Retrying in 30 seconds."
    } finally {
      clearTimeout(timeout)
      if (this.request === request) this.request = null
    }
  }

  measurement(data, time) {
    if (!Object.hasOwn(scopes, data.method)) throw new Error()
    let total = 0
    const groups = {}
    for (const row of this.rowTargets) {
      const key = row.dataset.group
      const group = data.groups[key]
      if (!group) continue
      if (!Number.isSafeInteger(group.kib) || group.kib < 0 || !Number.isSafeInteger(group.count) || group.count <= 0) throw new Error()
      total += group.kib
      groups[key] = { kib: group.kib, count: group.count }
    }
    if (!total) throw new Error()
    return { time, groups, total, data }
  }

  loadLive({active, id, hours, as_of: time, readings}) {
    if (this.hasEnableTarget) {
      this.enableTarget.hidden = active
      this.disableTarget.hidden = !active
      this.recordingIdTarget.value = id || ""
    }
    const latest = readings.at(-1)
    this.samples = readings.filter(([, data]) => data.method === latest[1].method)
      .map(([at, data]) => this.measurement(data, at))
    const current = this.samples.at(-1)
    this.render(current, time)
    const mode = hours ? hours + "-hour recording" : "ongoing"
    const status = active ? "Monitoring enabled · " + mode + "." : "Monitoring disabled."
    this.statusTarget.textContent = status + (current ? " Last sample " + new Date(current.time).toLocaleString() : " No readings yet.")
    if (current) this.describe(current.data)
    else this.scopeTarget.textContent = ""
  }

  loadRecording({started, ends, readings}) {
    this.started = started
    this.ends = ends
    this.saved = readings.map(([time, data]) => this.measurement(data, time))
    this.pickerTarget.replaceChildren()
    this.pickerTarget.disabled = this.saved.length === 0
    if (!this.saved.length) {
      this.statusTarget.textContent = "No samples were captured yet."
      return
    }
    const options = this.saved.map((s, index) => {
      const time = new Date(s.time).toISOString().slice(11, 19)
      return new Option(time + " UTC · " + mb(s.total), index)
    })
    this.pickerTarget.replaceChildren(...options.reverse())
    this.selectReading()
  }

  selectReading() {
    const current = this.saved[Number(this.pickerTarget.value)]
    this.samples = this.saved.filter(s => s.data.method === current.data.method)
    this.render(current, this.ends)
    this.describe(current.data)
    const expected = Math.ceil((Math.min(this.ends, Date.now()) - this.started) / period)
    const missed = Math.max(0, expected - this.saved.length)
    let message = this.saved.length + " saved · " + missed + " missing"
    if (this.samples.length !== this.saved.length) message += " · Comparing only readings with the selected measurement method."
    if (Date.now() < this.ends) message += " · Recording in progress. Reload for new readings."
    this.statusTarget.textContent = message
  }

  describe(data) {
    const notes = [scopes[data.method]]
    if (data.skipped) notes.push("Processes without a reading: " + data.skipped + ".")
    if (data.incomplete_tree) notes.push("Some child processes could not be enumerated.")
    if (data.roles_unavailable) notes.push("Queue roles unavailable. Children are included in Other.")
    this.scopeTarget.textContent = notes.join(" ")
  }

  render(current, time) {
    if (!this.savedValue) this.samples = this.samples.filter(s => s.time > time - windowMs).slice(-60)
    this.totalTarget.textContent = mb(current?.total)
    this.typicalTarget.textContent = mb(median(this.samples.map(s => s.total)))
    this.countTarget.textContent = this.samples.length
    const ranking = []
    for (const row of this.rowTargets) {
      const key = row.dataset.group
      const now = current?.groups[key]
      const measured = this.samples.filter(s => s.groups[key])
      const typical = median(measured.map(s => s.groups[key].kib))
      const percent = median(measured.map(s => 100 * s.groups[key].kib / s.total))
      const values = [now?.count ?? "—", mb(now?.kib), now ? share(100 * now.kib / current.total) : "—", mb(typical), share(percent)]
      row.querySelectorAll("td").forEach((cell, i) => cell.textContent = values[i])
      if (measured.length) ranking.push({ label: row.querySelector("th").textContent, typical, percent, samples: measured.length })
    }
    this.rankingTarget.replaceChildren()
    for (const group of ranking.sort((a, b) => b.typical - a.typical).slice(0, 4)) {
      const item = document.createElement("li")
      const value = document.createElement("strong")
      const bar = document.createElement("meter")
      const count = document.createElement("small")
      item.append(group.label, value, bar, count)
      value.textContent = mb(group.typical) + " · " + share(group.percent)
      bar.max = 100
      bar.value = group.percent
      bar.setAttribute("aria-label", group.label + " typical share")
      count.textContent = group.samples + (group.samples === 1 ? " sample" : " samples")
      this.rankingTarget.append(item)
    }
    this.drawHistory(time)
  }

  drawHistory(time) {
    const chart = this.historyTarget
    chart.replaceChildren()
    this.readingsTarget.replaceChildren()
    const peak = Math.max(0, ...this.samples.map(s => s.total))
    chart.setAttribute("aria-label", peak ? "Total memory, peak " + mb(peak) : "No measurements")
    const columns = new Map()
    for (const sample of this.samples) {
      const slot = this.savedValue
        ? Math.min(60, 1 + Math.floor(60 * (sample.time - this.started) / Math.max(1, this.ends - this.started)))
        : Math.max(1, 60 - Math.round((time - sample.time) / period))
      if (!columns.has(slot) || columns.get(slot).total < sample.total) columns.set(slot, sample)
      if (!this.savedValue) {
        const reading = document.createElement("li")
        reading.textContent = new Date(sample.time).toLocaleTimeString() + " · " + mb(sample.total)
        this.readingsTarget.prepend(reading)
      }
    }
    for (const [slot, sample] of columns) {
      const bar = document.createElement("span")
      bar.style.gridColumn = slot
      bar.style.height = 100 * sample.total / peak + "%"
      const label = document.createElement("b")
      label.textContent = mb(sample.total)
      bar.append(label)
      bar.title = new Date(sample.time).toLocaleTimeString() + " · " + label.textContent
      chart.append(bar)
    }
    this.placeLabels()
  }

  placeLabels() {
    // Prefer the newest bar, reserving horizontal space for each visible label.
    const chart = this.historyTarget
    const left = chart.getBoundingClientRect().left
    let available = Infinity
    const labels = Array.from(chart.querySelectorAll("b")).reverse()
    for (const label of labels) {
      label.style.right = "0"
      let bounds = label.getBoundingClientRect()
      if (bounds.left < left) {
        label.style.right = (bounds.left - left) + "px"
        bounds = label.getBoundingClientRect()
      }
      const fits = bounds.left >= left - 1 && bounds.right <= available
      label.style.visibility = fits ? "visible" : "hidden"
      if (fits) available = bounds.left - 12
    }
  }
}

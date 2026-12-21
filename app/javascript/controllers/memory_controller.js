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
const ms = value => value == null ? "—" : value.toLocaleString() + " ms"
const share = value => value == null ? "—" : value.toFixed(1) + "%"

export default class extends Controller {
  static targets = ["pages", "slowest", "metric", "interval", "track", "quota", "legend", "enable", "disable", "recordingId", "status", "scope", "total", "typical", "count", "row", "ranking", "history", "readings", "picker"]
  static values = { url: String, saved: Boolean, allowance: Number }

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
    const limit = Number.isSafeInteger(data.quota_bytes) && data.quota_bytes > 0 ? data.quota_bytes / 1024 : null
    const dyno = Number.isSafeInteger(data.dyno_bytes) && data.dyno_bytes > 0 ? data.dyno_bytes / 1024 : null
    const process = data.ram_bytes == null && data.process_ram_kib != null
    const ram = process ? data.process_ram_kib : data.ram_bytes == null ? null : data.ram_bytes / 1024
    const swap = process && data.method === "pss_swap" ? total - ram : data.swap_bytes == null ? null : data.swap_bytes / 1024
    return { time, groups, total, data, limit, dyno, ram, swap, process,
      pswpin: data.interval?.pswpin, pswpout: data.interval?.pswpout,
      response: data.interval?.response?.p95, database: data.interval?.database?.p95 }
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
      this.samples = []
      this.renderPages(null)
      this.statusTarget.textContent = "No samples were captured yet."
      return
    }
    const options = this.saved.map((s, index) => {
      const time = new Date(s.time).toISOString().slice(11, 19)
      return new Option(time + " UTC · " + mb(s.dyno ?? s.total) + (s.limit ? " · " + share(100 * (s.dyno ?? s.total) / s.limit) : ""), index)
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
    if (data.threaded_queue) notes.unshift("Solid Queue is running in threads. Web includes background jobs, dispatch and scheduling.")
    if (data.skipped) notes.push("Processes without a reading: " + data.skipped + ".")
    if (data.incomplete_tree) notes.push("Some child processes could not be enumerated.")
    if (data.roles_unavailable) notes.push("Queue roles unavailable. Children are included in Other.")
    this.scopeTarget.textContent = notes.join(" ")
  }

  quotaText(sample) {
    if (!sample && !this.savedValue && this.allowanceValue > 0) return "RAM allowance at page load · " + mb(this.allowanceValue / 1024)
    if (!sample?.limit) return "RAM allowance unavailable for this reading."
    const used = sample.dyno ?? sample.total
    const delta = used - sample.limit
    const amount = Math.abs(delta) < 102.4 ? "<0.1 MB" : mb(Math.abs(delta))
    const state = delta === 0 ? "At limit" : delta > 0 ? amount + " over limit" : amount + " below limit"
    const source = sample.dyno ? "Dyno including swap" : "Process estimate"
    return source + " · " + mb(used) + " of " + mb(sample.limit) + " · " + share(100 * used / sample.limit) + " · " + state
  }

  render(current, time) {
    this.quotaTarget.textContent = this.quotaText(current)
    const delta = current?.limit ? (current.dyno ?? current.total) - current.limit : null
    this.quotaTarget.classList.toggle("at-limit", delta !== null && delta >= 0)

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
    this.renderPages(current)
    this.renderInterval(current)
    this.drawHistory(time)
  }

  renderPages(current) {
    const byPage = new Map()
    for (const sample of this.samples) {
      for (const row of sample.data.interval?.pages ?? []) {
        const previous = byPage.get(row.page)
        if (!previous || row.ms > previous.ms) byPage.set(row.page, { ...row, time: sample.time })
      }
    }
    const rows = Array.from(byPage.values()).sort((a, b) => b.ms - a.ms).slice(0, 10)
    const peak = current?.data.interval?.pages?.[0]
    const label = this.savedValue ? "Selected interval" : "Latest interval"
    this.slowestTarget.textContent = peak ? label + " · " + peak.page + " · " + ms(peak.ms) :
      rows.length ? label + " · No page timings" : "No page timings in these readings."
    this.pagesTarget.replaceChildren()
    for (const row of rows) {
      const item = document.createElement("li")
      const page = document.createElement("strong")
      page.textContent = row.page
      const timing = document.createElement("strong")
      timing.textContent = ms(row.ms)
      const details = document.createElement("small")
      const time = this.savedValue ? new Date(row.time).toISOString().slice(11, 19) + " UTC" : new Date(row.time).toLocaleTimeString()
      details.textContent = [time, "DB " + ms(row.db_ms),
        (row.queries ?? "—") + (row.queries === 1 ? " uncached query" : " uncached queries"),
        row.count + (row.count === 1 ? " request" : " requests") + " for this page in interval"].join(" · ")
      item.append(page, timing, details)
      this.pagesTarget.append(item)
    }
  }

  intervalValues(sample) {
    const interval = sample?.data?.interval
    const delta = interval?.swap_bytes ?? interval?.process_swap_bytes
    return [mb(sample?.ram), mb(sample?.swap), (delta > 0 ? "+" : "") + mb(delta == null ? null : delta / 1024),
      interval?.pswpin == null && interval?.pswpout == null ? "—" : (interval.pswpin ?? "—") + " / " + (interval.pswpout ?? "—"),
      interval?.capped ? "First 10,000" : interval?.requests ?? "—",
      ms(interval?.response?.median), ms(interval?.response?.p95), ms(interval?.database?.median), ms(interval?.database?.p95)]
  }

  renderInterval(sample) {
    const values = this.intervalValues(sample)
    this.metricTargets.forEach((target, index) => target.textContent = values[index])
    const notes = []
    if (sample?.ram != null) notes.push(sample.process ? "RAM and swap cover measured processes only." : "Dyno RAM includes cache.")
    if (!sample?.data?.interval) notes.push("Interval data needs two consecutive samples with timing enabled.")
    else if (!sample.data.interval.requests) notes.push("No page requests in this interval.")
    this.intervalTarget.textContent = notes.join(" ")
  }

  drawTracks(slots) {
    for (const track of this.trackTargets) {
      const key = track.dataset.key
      const pages = key === "pswpin" || key === "pswpout"
      const format = pages ? value => value.toLocaleString() : (key === "swap" || key === "ram") ? mb : ms
      const bars = track.querySelector(".memory-bars")
      bars.replaceChildren()
      const points = []
      for (const [slot, samples] of slots) {
        const available = samples.filter(s => s[key] != null)
        if (!available.length) continue
        const peak = available.reduce((a, b) => a[key] > b[key] ? a : b)
        points.push([slot, peak])
      }
      track.hidden = pages && !points.length
      const max = Math.max(0, ...points.map(([, sample]) => sample[key]))
      track.querySelector("small").textContent = points.length ? "Peak " + format(max) : "No readings"
      for (const [slot, sample] of points) {
        const bar = document.createElement("span")
        bar.style.gridColumn = slot
        bar.style.height = (max ? 100 * sample[key] / max : 0) + "%"
        bar.title = new Date(sample.time).toLocaleTimeString() + " · " + format(sample[key])
        bars.append(bar)
      }
    }
  }

  drawHistory(time) {
    const chart = this.historyTarget
    chart.replaceChildren()
    this.readingsTarget.replaceChildren()
    const values = this.samples.map(s => ({...s, usage: s.dyno ?? s.total}))
    const peak = Math.max(0, ...values.map(s => s.usage))
    const limits = new Set(values.map(s => s.limit))
    const scale = Math.max(peak, ...values.map(s => s.limit || 0))
    const notes = []
    if (values.some(s => s.dyno)) notes.push("Dyno readings include cache and swap.")
    if (values.some(s => !s.dyno)) notes.push("Where dyno totals are unavailable, bars use measured processes only.")
    if (values.some(s => s.limit)) notes.push("Dashed line = 100% of RAM" + (limits.size === 1 ? " (" + mb(values[0].limit) + ")." : " at the time of each reading."))
    if (values.some(s => !s.limit)) notes.push("No limit comparison for readings without a recorded allowance.")
    this.legendTarget.textContent = notes.join(" ")

    chart.setAttribute("aria-label", peak ? "Total memory, peak " + mb(peak) : "No measurements")
    const columns = new Map()
    const slots = new Map()
    for (const sample of values) {
      const slot = this.savedValue
        ? Math.min(60, 1 + Math.floor(60 * (sample.time - this.started) / Math.max(1, this.ends - this.started)))
        : Math.max(1, 60 - Math.round((time - sample.time) / period))
      if (!slots.has(slot)) slots.set(slot, [])
      slots.get(slot).push(sample)
      if (!columns.has(slot) || columns.get(slot).usage < sample.usage) columns.set(slot, sample)
      if (!this.savedValue) {
        const reading = document.createElement("li")
        reading.textContent = new Date(sample.time).toLocaleTimeString() + " · " + mb(sample.usage) + " · " + this.quotaText(sample)
        const metrics = this.intervalValues(sample)
        this.metricTargets.forEach((target, index) => {
          if (metrics[index] !== "—") reading.append(" · " + target.previousElementSibling.textContent + " " + metrics[index])
        })
        this.readingsTarget.prepend(reading)
      }
    }
    this.drawTracks(slots)
    for (const [slot, sample] of columns) {
      const bar = document.createElement("span")
      bar.style.gridColumn = slot
      bar.style.height = 100 * sample.usage / scale + "%"
      if (sample.limit && sample.usage >= sample.limit) bar.classList.add("at-limit")

      const label = document.createElement("b")
      label.textContent = mb(sample.usage)
      bar.append(label)
      bar.title = new Date(sample.time).toLocaleTimeString() + " · " + label.textContent + " · " + this.quotaText(sample)
      chart.append(bar)
    }
    for (const [slot, sample] of columns) {
      if (!sample.limit) continue
      const line = document.createElement("i")
      line.className = "memory-limit"
      line.style.gridColumn = limits.size === 1 ? "1 / -1" : slot
      line.style.bottom = 100 * sample.limit / scale + "%"
      chart.prepend(line)
      if (limits.size === 1) break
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

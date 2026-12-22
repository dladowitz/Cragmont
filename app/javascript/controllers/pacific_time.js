const clock = { timeZone: "America/Los_Angeles", hour12: true, hour: "numeric", minute: "2-digit", timeZoneName: "short" }
const minute = new Intl.DateTimeFormat("en-US", clock)
const second = new Intl.DateTimeFormat("en-US", { ...clock, second: "2-digit" })
const timestamp = new Intl.DateTimeFormat("en-US", {
  ...clock, second: "2-digit", month: "short", day: "numeric", year: "numeric"
})

export const pacificTime = value => minute.format(new Date(value))
export const pacificTimeWithSeconds = value => second.format(new Date(value))
export const pacificTimestamp = value => timestamp.format(new Date(value))

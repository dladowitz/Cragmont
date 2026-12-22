export function reachedWaiverEnd(waiver, canvas, notice) {
  const ready = waiver.clientHeight > 0 && waiver.scrollTop + waiver.clientHeight >= waiver.scrollHeight - 2
  canvas.classList.toggle("disabled", !ready)
  canvas.setAttribute("aria-disabled", String(!ready))
  if (ready) {
    notice.classList.add("is-ready")
    notice.textContent = "You can now sign below."
  }
  return ready
}

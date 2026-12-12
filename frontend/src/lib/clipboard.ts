// Copy over http://<lan-ip> too: the async Clipboard API only exists in a secure
// context (HTTPS/localhost), so fall back to a hidden-textarea execCommand('copy'),
// which works on plain HTTP. Returns whether anything landed on the clipboard.
export function copyText(text: string): boolean {
  // 1) modern API when available (secure context) — fire and forget
  if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
    navigator.clipboard.writeText(text).catch(() => legacyCopy(text))
    return true
  }
  // 2) legacy fallback (works on http://LAN)
  return legacyCopy(text)
}

function legacyCopy(text: string): boolean {
  try {
    const ta = document.createElement('textarea')
    ta.value = text
    ta.setAttribute('readonly', '')
    ta.style.position = 'fixed'
    ta.style.top = '-1000px'
    ta.style.opacity = '0'
    document.body.appendChild(ta)
    ta.select()
    ta.setSelectionRange(0, text.length)
    const ok = document.execCommand('copy')
    document.body.removeChild(ta)
    return ok
  } catch {
    return false
  }
}

import { Controller } from "@hotwired/stimulus"

// The hosted demo (5b): look only. A form that would change something or start a check is stopped here, before it is
// sent and before any confirmation it asks for, with the one line the app answers it with (the app refuses it anyway).
// Its buttons say so: muted by the stylesheet, and named so on hover or focus. A form that only reads (a filter, a
// search) works as ever.
export default class extends Controller {
  static targets = ["notice"]

  connect() {
    this.stop = this.stop.bind(this)
    this.explain = this.explain.bind(this)
    // On the window, in capture: ahead of Turbo's own listener on the document, so nothing is sent or confirmed.
    window.addEventListener("submit", this.stop, true)
    document.addEventListener("pointerover", this.explain, true)
    document.addEventListener("focusin", this.explain, true)
  }

  disconnect() {
    window.removeEventListener("submit", this.stop, true)
    document.removeEventListener("pointerover", this.explain, true)
    document.removeEventListener("focusin", this.explain, true)
    clearTimeout(this.timer)
  }

  stop(event) {
    const form = event.target
    if (!(form instanceof HTMLFormElement) || this.reads(form, event.submitter)) return

    event.preventDefault()
    event.stopImmediatePropagation()
    this.say()
  }

  explain(event) {
    const control = event.target.closest?.("button, input[type=submit]")
    if (!control || control.type === "button" || !control.form || this.reads(control.form, control)) return

    control.title = this.noticeTarget.textContent.trim()
    control.setAttribute("aria-disabled", "true")
  }

  // A GET form only reads; any other, or one carrying Rails' hidden _method, would change something.
  reads(form, submitter) {
    const method = (submitter?.getAttribute("formmethod") || form.getAttribute("method") || "get").toLowerCase()
    return method === "get" && !form.querySelector("input[name='_method']")
  }

  say() {
    const notice = this.noticeTarget
    notice.hidden = false
    notice.classList.remove("shown")
    void notice.offsetWidth // starts its fade again
    notice.classList.add("shown")
    clearTimeout(this.timer)
    this.timer = setTimeout(() => { notice.hidden = true }, 4000)
  }
}

import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["description", "link", "toggle"]

  connect() {
    this.expanded = this.toggleTarget.getAttribute("aria-expanded") === "true"
    this.resizeObserver = new ResizeObserver(() => this.refresh())
    this.resizeObserver.observe(this.element)
  }

  disconnect() {
    this.resizeObserver.disconnect()
  }

  toggle() {
    this.render(!this.expanded, true)
  }

  refresh() {
    const description = this.descriptionTarget
    this.setClamped(true)
    const clampedHeight = description.getBoundingClientRect().height
    this.setClamped(false)
    const clipped = description.getBoundingClientRect().height > clampedHeight

    this.render(clipped && this.expanded, clipped)
  }

  render(expanded, clipped) {
    this.expanded = expanded
    this.toggleTarget.setAttribute("aria-expanded", expanded)
    this.toggleTarget.hidden = !clipped
    this.linkTarget.hidden = clipped && !expanded
    this.setClamped(!expanded)
  }

  setClamped(clamped) {
    this.descriptionTarget.classList.toggle("line-clamp-1", clamped)
    this.descriptionTarget.classList.toggle("md:line-clamp-3", clamped)
  }
}

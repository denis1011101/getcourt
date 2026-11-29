import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["panel", "input", "messages", "button", "spinner", "quickReplies", "menuButton", "attachment", "attachmentLabel", "removeAttachment"]
  static values = {
    url: String,
    open: { type: Boolean, default: false },
    connectionError: String,
    importHint: String,
    attachmentLabel: String
  }

  toggle() {
    this.openValue = !this.openValue
  }

  openValueChanged() {
    this.panelTarget.classList.toggle("hidden", !this.openValue)
    if (this.openValue) {
      this.inputTarget.focus()
      this.scrollToBottom()
    }
  }

  close() {
    this.openValue = false
  }

  async send(event) {
    event.preventDefault()
    if (this.inputTarget.disabled) return

    const message = this.inputTarget.value.trim()
    const screenshot = this.hasAttachmentTarget ? this.attachmentTarget.files[0] : null
    if (!message && !screenshot) return

    const body = new FormData()
    body.append("message", message)
    if (screenshot) body.append("screenshot", screenshot)
    if (this.importing) body.append("import_post", "1")
    if ((screenshot || this.importing) && this.draftSourceUrl) body.append("draft_source_url", this.draftSourceUrl)

    this.hideMenu()
    this.inputTarget.disabled = true
    if (this.hasAttachmentTarget) this.attachmentTarget.disabled = true
    this.spinnerTarget.classList.remove("hidden")
    const displayMessage = /<blockquote\b/i.test(message)
      ? message.match(/https?:\/\/(?:www\.)?threads\.(?:com|net)\/[^\s"'<>]+/i)?.[0] || message.slice(0, 200)
      : message
    this.appendMessage("user", [displayMessage, screenshot?.name].filter(Boolean).join("\n"))

    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "Accept": "application/json",
          "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content
        },
        body
      })
      const data = await response.json()
      this.appendMessage("assistant", data.reply || data.error || this.connectionErrorValue, data.reply_html)
      if (data.draft_html) this.appendDraft(data.draft_html)
      if (response.ok) {
        this.inputTarget.value = ""
        this.importing = data.needs_details === true
        this.draftSourceUrl = data.source_url
        if (this.hasAttachmentTarget) this.removeAttachment()
      }
    } catch {
      this.appendMessage("assistant", this.connectionErrorValue)
    } finally {
      this.inputTarget.disabled = false
      if (this.hasAttachmentTarget) this.attachmentTarget.disabled = false
      this.spinnerTarget.classList.add("hidden")
      this.inputTarget.focus()
    }
  }

  startImport() {
    this.hideMenu()
    this.importing = true
    this.draftSourceUrl = null
    this.appendMessage("assistant", this.importHintValue)
    this.inputTarget.focus()
  }

  resetToMenu() {
    this.importing = false
    this.draftSourceUrl = null
    this.inputTarget.value = ""
    if (this.hasAttachmentTarget) this.removeAttachment()
    this.messagesTarget.querySelector("[data-play-request-draft]")?.remove()
    if (this.hasQuickRepliesTarget) this.quickRepliesTarget.classList.remove("hidden")
    if (this.hasMenuButtonTarget) this.menuButtonTarget.classList.add("hidden")
    this.scrollToBottom()
    this.inputTarget.focus()
  }

  hideMenu() {
    if (this.hasQuickRepliesTarget) this.quickRepliesTarget.classList.add("hidden")
    if (this.hasMenuButtonTarget) this.menuButtonTarget.classList.remove("hidden")
  }

  pasteScreenshot(event) {
    if (!this.hasAttachmentTarget || this.attachmentTarget.disabled) return

    const screenshot = Array.from(event.clipboardData?.files || []).find(file => file.type.startsWith("image/"))
    if (!screenshot) return

    event.preventDefault()
    const transfer = new DataTransfer()
    transfer.items.add(screenshot)
    this.attachmentTarget.files = transfer.files
    this.updateAttachment()
  }

  updateAttachment() {
    const screenshot = this.attachmentTarget.files[0]
    this.attachmentLabelTarget.textContent = `📎 ${screenshot?.name || this.attachmentLabelValue}`
    this.removeAttachmentTarget.classList.toggle("hidden", !screenshot)
  }

  removeAttachment() {
    this.attachmentTarget.value = ""
    this.updateAttachment()
  }

  appendDraft(html) {
    this.messagesTarget.querySelector("[data-play-request-draft]")?.remove()
    const draft = document.createElement("div")
    draft.dataset.playRequestDraft = ""
    draft.className = "rounded-xl bg-white dark:bg-slate-800"
    draft.innerHTML = html
    this.messagesTarget.appendChild(draft)
    this.messagesTarget.scrollTop = draft.offsetTop
  }

  updateGameAction(event) {
    event.target.form.querySelector("button[value='game']")?.classList.toggle("hidden", event.target.value !== "partner")
  }

  quickSend(event) {
    const message = event.params.message
    if (!message) return
    this.hideMenu()
    this.inputTarget.value = message
    this.importing = false
    this.inputTarget.focus()
    if (event.params.mode === "insert") return
    this.send(event)
  }

  handleKey(event) {
    if (event.key === "Enter" && !event.shiftKey) {
      event.preventDefault()
      this.send(event)
    }
  }

  appendMessage(role, text, html = null) {
    const isUser = role === "user"
    const div = document.createElement("div")
    div.className = isUser
      ? "flex justify-end"
      : "flex justify-start"

    const bubble = document.createElement("div")
    bubble.className = isUser
      ? "max-w-[80%] rounded-2xl rounded-br-sm bg-indigo-600 text-white px-3 py-2 text-sm whitespace-pre-wrap"
      : "max-w-[80%] rounded-2xl rounded-bl-sm bg-gray-100 dark:bg-slate-700 text-gray-900 dark:text-slate-100 px-3 py-2 text-sm whitespace-pre-wrap"

    if (!isUser && html) {
      bubble.innerHTML = html
    } else {
      bubble.textContent = text
    }
    div.appendChild(bubble)
    this.messagesTarget.appendChild(div)
    this.scrollToBottom()
  }

  scrollToBottom() {
    this.messagesTarget.scrollTop = this.messagesTarget.scrollHeight
  }
}

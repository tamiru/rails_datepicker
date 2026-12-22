import { Controller } from "@hotwired/stimulus"
import {
  MONTHS, WEEKDAYS, addDays, calendarParts, daysBetween, encodeEthiopicInteger,
  formatDate, formatTime, hourLabel, labels, listSeparator, longDateLabel, monthLength,
  monthName, monthYearLabel, nextAvailableDate, parseFormatted, parseIso, parseTime,
  partsToGregorian, presetRange, shiftMonth, splitDateTime, splitRange, toIso, validTime, yearRange
} from "rails-datepicker/calendar"

const MONTH_WIDTH = 288
const PRESETS_WIDTH = 152
const VIEWPORT_MARGIN = 8
const YEARS_PER_PAGE = 12
const PICKER_COLUMNS = 3

export default class extends Controller {
  static targets = [
    "input", "canonical", "trigger", "popover", "view", "titles", "grid", "preset", "summary",
    "hourSelect", "minuteSelect", "calendarSelect", "localeToggle", "previousButton", "nextButton", "todayButton", "status"
  ]

  static values = {
    mode: { type: String, default: "single" },
    months: { type: Number, default: 1 },
    time: { type: Boolean, default: false },
    timeFormat: { type: String, default: "h24" },
    timeStep: { type: Number, default: 5 },
    defaultTime: { type: String, default: "00:00" },
    calendar: { type: String, default: "ethiopian" },
    displayCalendar: String,
    locale: { type: String, default: "am" },
    format: { type: String, default: "YYYY-MM-DD" },
    theme: { type: String, default: "auto" },
    weekStart: { type: String, default: "sunday" },
    ethiopicNumerals: { type: Boolean, default: false },
    dualDates: { type: Boolean, default: false },
    localeFollowsCalendar: { type: Boolean, default: false },
    inline: { type: Boolean, default: false },
    min: String,
    max: String,
    disabledDates: { type: Array, default: [] },
    yearsBefore: { type: Number, default: 100 },
    yearsAfter: { type: Number, default: 20 },
    selected: String
  }

  initialize() {
    this.handleOutside = this.handleOutside.bind(this)
    this.reposition = this.reposition.bind(this)
  }

  connect() {
    this.disabledSet = new Set(this.disabledDatesValue)
    this.pendingStart = null
    this.picker = null
    this.loadSelection()
    this.renderedText = this.inputTarget.value
    this.viewDate = this.selectedDate || this.todayDate()
    this.opened = this.inlineValue
    this.popoverTarget.hidden = !this.opened
    this.updateLayout()
    this.render()
    document.addEventListener("pointerdown", this.handleOutside)
    window.addEventListener("resize", this.reposition)
    window.addEventListener("scroll", this.reposition, true)
    if (this.inlineValue) {
      // Inline calendars can start hidden (tabs, dialogs), so follow their own width.
      this.resizeObserver = new ResizeObserver(() => { if (this.updateLayout()) this.render() })
      this.resizeObserver.observe(this.element)
    }
  }

  disconnect() {
    document.removeEventListener("pointerdown", this.handleOutside)
    window.removeEventListener("resize", this.reposition)
    window.removeEventListener("scroll", this.reposition, true)
    this.resizeObserver?.disconnect()
  }

  // `dates` holds the committed selection in order: at most one date in single
  // mode, [start, end] in range mode, and any number in multiple mode.
  loadSelection() {
    const submitted = this.canonicalTargets.map(target => target.value).filter(Boolean)
    const values = submitted.length ? submitted : this.selectedValue.split(",").filter(Boolean)
    const dates = values.map(value => this.safeParseIso(value.split("T")[0])).filter(Boolean)
    const time = values[0]?.split("T")[1]
    this.time = validTime(time) ? time : this.defaultTimeValue
    if (this.rangeMode) this.dates = dates.length === 2 && dates[0] <= dates[1] ? dates : []
    else this.dates = this.multipleMode ? this.sortDates(dates) : dates.slice(0, 1)
  }

  get rangeMode() { return this.modeValue === "range" }
  get multipleMode() { return this.modeValue === "multiple" }
  get selectedDate() { return this.dates[0] || null }

  // Opening / closing

  toggle(event) {
    event.preventDefault()
    this.opened ? this.close() : this.open()
  }

  open() {
    if (this.inlineValue || this.inputTarget.disabled) return
    this.opened = true
    this.picker = null
    this.viewDate = this.selectedDate || this.todayDate()
    this.popoverTarget.hidden = false
    this.inputTarget.setAttribute("aria-expanded", "true")
    this.updateLayout()
    this.render()
    requestAnimationFrame(() => {
      if (!this.opened) return
      this.positionPopover()
      this.focusPreferredDay()
    })
  }

  close({ restoreFocus = false } = {}) {
    if (this.inlineValue) return
    this.opened = false
    this.pendingStart = null
    this.popoverTarget.hidden = true
    this.inputTarget.setAttribute("aria-expanded", "false")
    if (restoreFocus) (this.hasTriggerTarget ? this.triggerTarget : this.inputTarget).focus()
  }

  done(event) {
    event.preventDefault()
    this.close({ restoreFocus: true })
  }

  inputClick() {
    if (this.inputTarget.readOnly && !this.opened) this.open()
  }

  // Closes the popover when keyboard focus leaves the component (e.g. Tab to
  // the next field). A null relatedTarget is ignored because some browsers
  // report it while a click on a non-focusable button is still in progress.
  focusOut(event) {
    if (!this.opened || this.inlineValue) return
    const next = event.relatedTarget
    if (next && !this.element.contains(next)) this.close()
  }

  handleOutside(event) {
    if (this.opened && !this.inlineValue && !this.element.contains(event.target)) this.close()
  }

  reposition() {
    if (!this.opened || this.inlineValue) return
    if (this.updateLayout()) this.render()
    this.positionPopover()
  }

  // Selection

  selectDate(event) {
    event.preventDefault()
    const date = this.safeParseIso(event.currentTarget.dataset.iso)
    if (this.inputTarget.disabled || !date || this.restricted(date)) return
    if (this.rangeMode) return this.selectRangeDate(date)
    if (this.multipleMode) return this.toggleDate(date)

    this.commit([date])
    this.timeValue || this.inlineValue ? this.focusDate(date) : this.close({ restoreFocus: true })
  }

  // The first choice starts a range and the second completes it, in either
  // order. A range cannot span unavailable dates, so such a choice starts over.
  selectRangeDate(date) {
    const range = this.pendingStart && this.sortDates([this.pendingStart, date], { unique: false })
    if (range && !this.rangeBlocked(...range)) {
      this.pendingStart = null
      this.commit(range)
      this.inlineValue ? this.focusDate(date) : this.close({ restoreFocus: true })
      return
    }
    this.pendingStart = date
    this.previewDate = date
    this.render()
    this.focusDate(date)
    this.announce(labels(this.localeValue).choose_end)
  }

  toggleDate(date) {
    const iso = toIso(date)
    const remaining = this.dates.filter(selected => toIso(selected) !== iso)
    this.commit(remaining.length === this.dates.length ? this.sortDates([...remaining, date]) : remaining)
    this.focusDate(date)
    this.announce(this.summaryText())
  }

  // Previews the range between the chosen start and the hovered or focused day.
  previewRange(event) {
    if (!this.pendingStart) return
    const day = event.target.closest("[data-rdp-day]")
    if (!day || day.disabled) return
    this.previewDate = parseIso(day.dataset.iso)
    this.paintSelection()
    this.renderSummary()
  }

  applyPreset(event) {
    event.preventDefault()
    const range = this.presetDates(event.currentTarget)
    if (this.inputTarget.disabled || !range || !this.rangeAvailable(range)) return
    this.pendingStart = null
    this.picker = null
    this.commit(range)
    this.close({ restoreFocus: true })
  }

  presetDates({ dataset }) {
    if (dataset.preset) return presetRange(dataset.preset, this.todayDate(), this.calendarValue)
    const range = [this.safeParseIso(dataset.start), this.safeParseIso(dataset.end)]
    return range.every(Boolean) ? range : null
  }

  // Selects today in a single-date field; other modes only move the view there.
  today(event) {
    event.preventDefault()
    if (this.inputTarget.disabled) return
    const date = this.todayDate()
    if (this.restricted(date)) return
    this.picker = null
    if (this.rangeMode || this.multipleMode) {
      this.ensureVisible(date)
      this.render()
      this.focusDate(date)
      return
    }
    this.commit([date])
    this.timeValue ? this.focusDate(date) : this.close({ restoreFocus: true })
  }

  selectTime() {
    this.time = `${this.hourSelectTarget.value}:${this.minuteSelectTarget.value}`
    if (this.dates.length) this.commit(this.dates)
  }

  clear(event) {
    event.preventDefault()
    if (this.inputTarget.disabled) return

    const changed = this.dates.length > 0
    this.resetSelection()
    this.setInputText("")
    this.dispatchChanges()
    if (changed) this.dispatchSelection()
    this.render()
    if (this.rangeMode || this.multipleMode) this.announce(this.summaryText())
    else this.close({ restoreFocus: true })
  }

  input() {
    this.setValidity("")
  }

  validate() {
    const value = this.inputTarget.value.trim()
    const copy = labels(this.localeValue)
    if (!value) {
      if (this.inputTarget.required) this.setValidity(copy.invalid)
      else if (this.dates.length || this.canonicalTargets.some(target => target.value)) this.clearWithoutEvent()
      return
    }
    // Re-rendering an untouched field would swallow a click on a day that
    // blurred the input, so only its availability is checked.
    if (value === this.renderedText.trim() && !this.inputTarget.validationMessage) {
      if (this.dates.some(date => this.restricted(date))) this.setValidity(copy.unavailable)
      return
    }
    try {
      const { dates, time } = this.parseInput(value)
      if (dates.some(date => this.restricted(date)) || (this.rangeMode && this.rangeBlocked(...dates))) {
        throw new RangeError(copy.unavailable)
      }
      this.time = time
      this.pendingStart = null
      this.commit(dates)
    } catch (error) {
      this.setValidity([copy.unavailable, copy.incomplete].includes(error.message) ? error.message : copy.invalid)
    }
  }

  parseInput(value) {
    const calendar = this.displayCalendarValue || this.calendarValue
    const parse = text => parseFormatted(text, this.formatValue, calendar)
    if (this.rangeMode) {
      const parts = splitRange(value)
      if (parts.length !== 2 || !parts.every(Boolean)) {
        parts.filter(Boolean).forEach(parse)
        throw new RangeError(labels(this.localeValue).incomplete)
      }
      return { dates: this.sortDates(parts.map(parse), { unique: false }), time: this.time }
    }
    if (this.multipleMode) {
      const separator = listSeparator(this.formatValue) === "; " ? ";" : /[,;፣]/
      return { dates: this.sortDates(value.split(separator).filter(text => text.trim()).map(parse)), time: this.time }
    }
    if (!this.timeValue) return { dates: [parse(value)], time: this.time }
    const { date, time } = splitDateTime(value)
    return { dates: [parse(date)], time: time ? parseTime(time, this.timeFormatValue) : this.time }
  }

  // Calendar and language switches

  switchCalendar(event) {
    event?.preventDefault()
    this.setCalendar(this.calendarValue === "ethiopian" ? "gregorian" : "ethiopian")
  }

  selectCalendar(event) {
    this.setCalendar(event.currentTarget.value)
  }

  setCalendar(calendar) {
    if (this.inputTarget.disabled || calendar === this.calendarValue) return
    const anchor = partsToGregorian({ ...calendarParts(this.viewDate, this.calendarValue), day: 1 }, this.calendarValue)
    const selected = [this.pendingStart, ...this.dates].find(date => date && this.dateVisible(date))
    this.calendarValue = calendar
    if (this.localeFollowsCalendarValue) this.localeValue = this.calendarValue === "ethiopian" ? "am" : "en"
    this.viewDate = anchor
    if (selected) this.ensureVisible(selected)
    this.picker = null
    if (this.dates.length) this.setInputText(this.formatSelection())
    this.render()
    this.announceView()
    if (this.inputTarget.validationMessage) this.validate()
    this.reposition()
  }

  switchLocale(event) {
    event.preventDefault()
    if (this.inputTarget.disabled) return
    this.localeValue = this.localeValue === "am" ? "en" : "am"
    if (this.timeValue && this.dates.length && !this.inputTarget.validationMessage) this.setInputText(this.formatSelection())
    this.render()
    if (this.inputTarget.validationMessage) this.validate()
    this.reposition()
  }

  formatSelection() {
    const calendar = this.displayCalendarValue || this.calendarValue
    const text = this.dates
      .map(date => formatDate(date, this.formatValue, calendar, this.ethiopicNumeralsValue))
      .join(this.rangeMode ? " – " : listSeparator(this.formatValue))
    return this.timeValue ? `${text} ${formatTime(this.time, this.timeFormatValue, this.localeValue)}` : text
  }

  setInputText(text) {
    this.inputTarget.value = text
    this.renderedText = text
  }

  // Month / year navigation

  previous() { this.navigate(-1) }
  next() { this.navigate(1) }
  previousMonth() { this.navigateMonths(-1) }
  nextMonth() { this.navigateMonths(1) }
  previousYear() { this.navigateYears(-1) }
  nextYear() { this.navigateYears(1) }

  // The header arrows step by month, year, or page of years depending on the view.
  navigate(direction) {
    if (!this.picker) return this.navigateMonths(direction)
    const step = this.picker.unit === "years" ? YEARS_PER_PAGE : 1
    const { first, last } = this.yearBounds()
    this.picker.year = Math.min(Math.max(this.picker.year + (direction * step), first), last)
    this.render()
    this.announceView()
  }

  navigateMonths(amount) {
    this.showMonth(shiftMonth(this.viewParts(), amount, this.calendarValue))
  }

  navigateYears(amount) {
    const parts = this.viewParts()
    this.showMonth({ year: parts.year + amount, month: parts.month })
  }

  showMonth({ year, month }) {
    // Pagume does not exist in every year length, but month 13 always does.
    this.viewDate = partsToGregorian({ year, month, day: 1 }, this.calendarValue)
    this.render()
    this.announceView()
  }

  showMonths(event) { this.openPicker("months", Number(event.currentTarget.dataset.pane)) }
  showYears(event) { this.openPicker("years", Number(event.currentTarget.dataset.pane)) }

  // Replaces the days with a grid of months or years for one of the visible panes.
  openPicker(unit, pane) {
    if (this.inputTarget.disabled) return
    const parts = this.picker || shiftMonth(this.viewParts(), pane, this.calendarValue)
    this.picker = { unit, pane: this.picker?.pane ?? pane, year: parts.year, month: parts.month }
    this.render()
    this.announceView()
    this.focusPickerCell()
  }

  closePicker() {
    const { pane, unit } = this.picker
    this.picker = null
    this.render()
    this.titlesTarget.querySelector(`[data-pane="${pane}"][data-unit="${unit}"]`)?.focus()
  }

  selectMonth(event) {
    const { pane, year } = this.picker
    const parts = shiftMonth({ year, month: Number(event.currentTarget.dataset.cell), day: 1 }, -pane, this.calendarValue)
    this.picker = null
    this.showMonth(parts)
    this.focusPreferredDay()
  }

  selectYear(event) {
    this.picker.year = Number(event.currentTarget.dataset.cell)
    this.picker.unit = "months"
    this.render()
    this.announceView()
    this.focusPickerCell()
  }

  focusPickerCell(value = this.picker.unit === "years" ? this.picker.year : this.picker.month) {
    const target = this.viewTarget.querySelector(`[data-cell="${value}"]:not(:disabled)`) || this.viewTarget.querySelector("[data-cell]:not(:disabled)")
    for (const cell of this.viewTarget.querySelectorAll("[data-cell]")) cell.tabIndex = cell === target ? 0 : -1
    target?.focus()
  }

  // Parts of the first visible month.
  viewParts() {
    return { ...calendarParts(this.viewDate, this.calendarValue), day: 1 }
  }

  monthOffset(date) {
    const count = MONTHS[this.calendarValue].en.length
    const parts = calendarParts(date, this.calendarValue)
    const view = this.viewParts()
    return ((parts.year - view.year) * count) + parts.month - view.month
  }

  dateVisible(date) {
    const offset = this.monthOffset(date)
    return offset >= 0 && offset < this.visibleMonths
  }

  // Moves the view only when `date` is not already in one of the visible months.
  ensureVisible(date) {
    if (this.dateVisible(date)) return false
    const month = { ...calendarParts(date, this.calendarValue), day: 1 }
    const lead = this.monthOffset(date) < 0 ? 0 : 1 - this.visibleMonths
    this.viewDate = partsToGregorian(shiftMonth(month, lead, this.calendarValue), this.calendarValue)
    return true
  }

  // Keyboard

  inputKeydown(event) {
    if (event.key === "ArrowDown") {
      event.preventDefault()
      this.open()
    } else if (event.key === "Enter") {
      this.validate()
    } else if (event.key === "Escape") {
      this.close()
    }
  }

  calendarKeydown(event) {
    const active = event.target.closest("[data-rdp-day]")
    if (event.key === "Escape") {
      event.preventDefault()
      if (this.picker) this.closePicker()
      else if (this.inlineValue && this.pendingStart) {
        const start = this.pendingStart
        this.pendingStart = null
        this.render()
        this.focusDate(start)
      } else this.close({ restoreFocus: true })
      return
    }
    if (this.picker && event.target.closest("[data-cell]")) return this.pickerKeydown(event)
    if (!active) return

    const current = parseIso(active.dataset.iso)
    const offsetInWeek = (Number(active.dataset.weekday) - this.weekStartIndex() + 7) % 7
    const isRestricted = date => this.restricted(date)
    const moves = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -7, ArrowDown: 7 }
    let next

    if (moves[event.key]) {
      // Skip over disabled dates instead of stopping at them.
      next = nextAvailableDate(current, moves[event.key], isRestricted, 400)
    } else if (event.key === "Home") {
      next = nextAvailableDate(addDays(current, -offsetInWeek - 1), 1, isRestricted, 7)
    } else if (event.key === "End") {
      next = nextAvailableDate(addDays(current, 7 - offsetInWeek), -1, isRestricted, 7)
    } else if (event.key === "PageUp" || event.key === "PageDown") {
      const direction = event.key === "PageUp" ? -1 : 1
      const monthsPerYear = this.calendarValue === "ethiopian" ? 13 : 12
      const amount = event.shiftKey ? direction * monthsPerYear : direction
      const target = partsToGregorian(shiftMonth(calendarParts(current, this.calendarValue), amount, this.calendarValue), this.calendarValue)
      next = this.restricted(target) ? this.nearestAvailable(target) : target
      if (!next) {
        event.preventDefault()
        return
      }
    } else return

    event.preventDefault()
    if (next) this.focusDate(next)
  }

  pickerKeydown(event) {
    const cells = [...this.viewTarget.querySelectorAll("[data-cell]")]
    const values = cells.filter(cell => !cell.disabled).map(cell => Number(cell.dataset.cell))
    const current = Number(event.target.closest("[data-cell]").dataset.cell)
    const moves = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -PICKER_COLUMNS, ArrowDown: PICKER_COLUMNS }

    if (event.key === "PageUp" || event.key === "PageDown") {
      event.preventDefault()
      this.navigate(event.key === "PageUp" ? -1 : 1)
      this.focusPickerCell(this.picker.unit === "years" ? this.picker.year : current)
      return
    }
    let next
    if (moves[event.key]) next = current + moves[event.key]
    else if (event.key === "Home") next = values[0]
    else if (event.key === "End") next = values[values.length - 1]
    else return

    event.preventDefault()
    if (this.picker.unit === "years") {
      const { first, last } = this.yearBounds()
      if (next < first || next > last) return
      this.picker.year = next
      if (!values.includes(next)) this.render()
    } else if (!values.includes(next)) return
    this.focusPickerCell(next)
  }

  nearestAvailable(date) {
    if (!this.restricted(date)) return date
    const isRestricted = candidate => this.restricted(candidate)
    return nextAvailableDate(date, 1, isRestricted, 31) || nextAvailableDate(date, -1, isRestricted, 31)
  }

  // Rendering

  render() {
    this.clampView()
    this.renderLocale()
    this.renderCalendarSelect()
    this.renderTitles()
    this.renderNavigation()
    if (this.picker) this.renderPicker()
    else this.renderMonths()
    this.renderTime()
    this.renderPresets()
    this.renderSummary()
  }

  renderLocale() {
    const copy = labels(this.localeValue)
    this.element.lang = this.localeValue
    for (const element of this.element.querySelectorAll("[data-rails-datepicker-label]")) {
      element.setAttribute("aria-label", copy[element.dataset.railsDatepickerLabel])
    }
    for (const element of this.element.querySelectorAll("[data-rails-datepicker-text]")) {
      element.textContent = copy[element.dataset.railsDatepickerText]
    }
    if (this.hasLocaleToggleTarget) {
      this.localeToggleTarget.hidden = this.localeFollowsCalendarValue
      this.localeToggleTarget.textContent = this.localeValue === "am" ? "English" : "አማርኛ"
      this.localeToggleTarget.setAttribute("aria-label", copy.switchLanguage)
    }
  }

  renderCalendarSelect() {
    if (!this.hasCalendarSelectTarget) return
    const copy = labels(this.localeValue)
    this.calendarSelectTarget.innerHTML = ["ethiopian", "gregorian"]
      .map(calendar => `<option value="${calendar}"${calendar === this.calendarValue ? " selected" : ""}>${copy[calendar]}</option>`)
      .join("")
    this.calendarSelectTarget.setAttribute("aria-label", copy.calendar)
    for (const calendar of ["ethiopian", "gregorian"]) {
      this.calendarSelectTarget.classList.toggle(`rdp__calendar-select--${calendar}`, calendar === this.calendarValue)
    }
  }

  yearBounds() {
    const calendar = this.calendarValue
    // Anchor the range to today and the selection so it does not drift every
    // time the user picks a different year.
    const min = this.minDate()
    const max = this.maxDate()
    return yearRange({
      anchors: [this.todayDate(), ...this.dates, this.viewDate].map(date => calendarParts(date, calendar).year),
      before: this.yearsBeforeValue,
      after: this.yearsAfterValue,
      minYear: min ? calendarParts(min, calendar).year : null,
      maxYear: max ? calendarParts(max, calendar).year : null
    })
  }

  // First and last year on the picker's current page.
  yearPage() {
    const start = Math.floor(this.picker.year / YEARS_PER_PAGE) * YEARS_PER_PAGE
    const { first, last } = this.yearBounds()
    return { start: Math.max(start, first), end: Math.min(start + YEARS_PER_PAGE - 1, last), first, last }
  }

  renderTitles() {
    const copy = labels(this.localeValue)
    const disabled = this.inputTarget.disabled ? " disabled" : ""
    const button = (unit, pane, text, label) =>
      `<button type="button" class="rdp__title" data-unit="${unit}" data-pane="${pane}" aria-label="${text}, ${label}" data-action="rails-datepicker#${unit === "years" ? "showYears" : "showMonths"}"${disabled}>${text}</button>`

    if (this.picker?.unit === "years") {
      const { start, end } = this.yearPage()
      this.titlesTarget.innerHTML = `<div class="rdp__title-group"><span class="rdp__title-text">${start} – ${end}</span></div>`
    } else if (this.picker) {
      this.titlesTarget.innerHTML = `<div class="rdp__title-group">${button("years", this.picker.pane, this.picker.year, copy.choose_year)}</div>`
    } else {
      this.titlesTarget.innerHTML = this.visibleParts().map((parts, pane) => {
        const month = monthName(parts.month, this.calendarValue, this.localeValue)
        return `<div class="rdp__title-group">${button("months", pane, month, copy.choose_month)}${button("years", pane, parts.year, copy.choose_year)}</div>`
      }).join("")
    }
  }

  renderNavigation() {
    const disabled = this.inputTarget.disabled
    const unit = this.picker ? (this.picker.unit === "years" ? "years" : "year") : "month"
    let previous
    let next
    if (this.picker) {
      const { start, end, first, last } = this.yearPage()
      previous = unit === "years" ? start > first : this.picker.year > first
      next = unit === "years" ? end < last : this.picker.year < last
    } else {
      const parts = this.viewParts()
      previous = this.monthAvailable(shiftMonth(parts, -1, this.calendarValue))
      next = this.monthAvailable(shiftMonth(parts, this.visibleMonths, this.calendarValue))
    }
    const copy = labels(this.localeValue)
    for (const [target, name, available] of [[this.previousButtonTarget, "previous", previous], [this.nextButtonTarget, "next", next]]) {
      target.disabled = disabled || !available
      target.dataset.railsDatepickerLabel = `${name}_${unit}`
      target.setAttribute("aria-label", copy[`${name}_${unit}`])
    }
    if (this.hasTodayButtonTarget) {
      this.todayButtonTarget.disabled = disabled || this.restricted(this.todayDate())
    }
  }

  renderPicker() {
    const { unit, year, month } = this.picker
    const calendar = this.calendarValue
    const today = calendarParts(this.todayDate(), calendar)
    const copy = labels(this.localeValue)
    const cells = []
    if (unit === "years") {
      const { start, end } = this.yearPage()
      for (let value = start; value <= end; value += 1) {
        cells.push({ value, text: value, current: value === year, today: value === today.year, disabled: false })
      }
    } else {
      const names = MONTHS[calendar][this.localeValue] || MONTHS[calendar].en
      names.forEach((name, index) => cells.push({
        value: index + 1,
        text: name,
        current: index + 1 === month,
        today: year === today.year && index + 1 === today.month,
        disabled: !this.monthAvailable({ year, month: index + 1 })
      }))
    }
    const action = unit === "years" ? "selectYear" : "selectMonth"
    const tabbable = cells.find(cell => cell.current && !cell.disabled) || cells.find(cell => !cell.disabled)
    this.viewTarget.innerHTML = `<div class="rdp__picker" role="group" aria-label="${unit === "years" ? copy.choose_year : copy.choose_month}">${cells.map(cell => {
      const classes = ["rdp__cell", cell.current && "rdp__cell--selected", cell.today && "rdp__cell--today"].filter(Boolean).join(" ")
      return `<button type="button" class="${classes}" data-cell="${cell.value}" tabindex="${cell === tabbable ? 0 : -1}" aria-pressed="${cell.current}"${cell.disabled ? " disabled" : ""} data-action="rails-datepicker#${action}">${cell.text}</button>`
    }).join("")}</div>`
  }

  visibleParts() {
    return Array.from({ length: this.visibleMonths }, (_, index) => shiftMonth(this.viewParts(), index, this.calendarValue))
  }

  renderMonths() {
    const days = WEEKDAYS[this.localeValue] || WEEKDAYS.en
    const ordered = [...days.slice(this.weekStartIndex()), ...days.slice(0, this.weekStartIndex())]
    // Day buttons carry full date labels, so the visual weekday row is hidden from assistive tech.
    const weekdays = `<div class="rdp__weekdays" aria-hidden="true">${ordered.map(day => `<span class="rdp__weekday">${day}</span>`).join("")}</div>`
    const visible = this.visibleParts()
    const tabbableIso = this.tabbableIso(visible)
    const multiselectable = this.rangeMode || this.multipleMode ? " aria-multiselectable=\"true\"" : ""
    this.viewTarget.innerHTML = `<div class="rdp__months">${visible.map(parts =>
      `<div class="rdp__month">${weekdays}<div class="rdp__grid" role="grid"${multiselectable} aria-label="${monthYearLabel(parts, this.calendarValue, this.localeValue)}" data-rails-datepicker-target="grid">${this.weeksHtml(parts, tabbableIso)}</div></div>`
    ).join("")}</div>`
    this.paintSelection()
  }

  weeksHtml(parts, tabbableIso) {
    const calendar = this.calendarValue
    const otherCalendar = calendar === "ethiopian" ? "gregorian" : "ethiopian"
    const copy = labels(this.localeValue)
    const firstDate = partsToGregorian({ year: parts.year, month: parts.month, day: 1 }, calendar)
    const offset = (firstDate.getUTCDay() - this.weekStartIndex() + 7) % 7
    const count = monthLength(parts.year, parts.month, calendar)
    const todayIso = toIso(this.todayDate())
    const cells = []

    for (let index = 0; index < Math.ceil((offset + count) / 7) * 7; index += 1) {
      const day = index - offset + 1
      if (day < 1 || day > count) {
        cells.push("<span class=\"rdp__day rdp__day--empty\" role=\"gridcell\"></span>")
        continue
      }
      const date = addDays(firstDate, day - 1)
      const iso = toIso(date)
      const disabled = this.restricted(date)
      const weekday = date.getUTCDay()
      const classes = ["rdp__day"]
      if (iso === todayIso) classes.push("rdp__day--today")
      if (weekday === 0 || weekday === 6) classes.push("rdp__day--weekend")

      let label = longDateLabel(date, calendar, this.localeValue)
      let secondary = ""
      if (this.dualDatesValue) {
        const otherDay = calendarParts(date, otherCalendar).day
        label += ` (${longDateLabel(date, otherCalendar, this.localeValue)})`
        secondary = `<span class="rdp__day-secondary${otherDay === 1 ? " rdp__day-secondary--first" : ""}" aria-hidden="true">${this.numeral(otherDay)}</span>`
        classes.push("rdp__day--dual")
      }
      if (iso === todayIso) label += `, ${copy.today_marker}`
      if (disabled) label += `, ${copy.unavailable_marker}`

      cells.push(`<button type="button" class="${classes.join(" ")}" role="gridcell" data-rdp-day data-iso="${iso}" data-weekday="${weekday}" data-label="${label}" tabindex="${iso === tabbableIso ? "0" : "-1"}"${iso === todayIso ? " aria-current=\"date\"" : ""}${disabled ? " disabled aria-disabled=\"true\"" : ""} data-action="rails-datepicker#selectDate"><span class="rdp__day-primary">${this.numeral(day)}</span>${secondary}</button>`)
    }

    const rows = []
    for (let index = 0; index < cells.length; index += 7) {
      rows.push(`<div class="rdp__week" role="row">${cells.slice(index, index + 7).join("")}</div>`)
    }
    return rows.join("")
  }

  // Applies the selection to the rendered days. Kept apart from rendering so a
  // range preview can follow the pointer without replacing the hovered button.
  paintSelection() {
    const copy = labels(this.localeValue)
    const [start, end] = this.shownRange().map(toIso)
    const selected = new Set(this.pendingStart ? [toIso(this.pendingStart)] : this.dates.map(toIso))
    for (const day of this.viewTarget.querySelectorAll("[data-rdp-day]")) {
      const { iso } = day.dataset
      const spans = this.rangeMode && start !== end
      const isStart = spans && iso === start
      const isEnd = spans && iso === end
      const within = spans && iso > start && iso < end
      day.classList.toggle("rdp__day--selected", selected.has(iso) || isStart || isEnd)
      day.classList.toggle("rdp__day--range-start", isStart)
      day.classList.toggle("rdp__day--range-end", isEnd)
      day.classList.toggle("rdp__day--in-range", within)
      day.setAttribute("aria-selected", String(selected.has(iso) || (within && !this.pendingStart)))
      let label = day.dataset.label
      if (this.rangeMode && selected.has(iso)) {
        if (this.pendingStart || iso === start) label += `, ${copy.range_start_marker}`
        if (!this.pendingStart && iso === end) label += `, ${copy.range_end_marker}`
      }
      day.setAttribute("aria-label", label)
    }
  }

  // The range on screen: the preview while choosing an end date, else the selection.
  shownRange() {
    if (!this.rangeMode) return []
    if (!this.pendingStart) return this.dates
    const range = this.sortDates([this.pendingStart, this.previewDate], { unique: false })
    return this.rangeBlocked(...range) ? [this.pendingStart, this.pendingStart] : range
  }

  renderTime() {
    if (!this.hasHourSelectTarget) return
    const [hour, minute] = this.time.split(":")
    const pad = number => String(number).padStart(2, "0")
    const option = (value, text, current) => `<option value="${value}"${value === current ? " selected" : ""}>${text}</option>`
    this.hourSelectTarget.innerHTML = Array.from({ length: 24 }, (_, index) => {
      const label = hourLabel(index, this.timeFormatValue, this.localeValue)
      return option(pad(index), `${label.hour} ${label.suffix}`.trim(), hour)
    }).join("")
    // Keep a stored minute that falls between steps instead of rounding it.
    const minutes = new Set([minute])
    for (let value = 0; value < 60; value += this.timeStepValue) minutes.add(pad(value))
    this.minuteSelectTarget.innerHTML = [...minutes].sort().map(value => option(value, value, minute)).join("")
  }

  renderPresets() {
    const current = this.pendingStart ? "" : this.dates.map(toIso).join()
    for (const button of this.presetTargets) {
      const range = this.presetDates(button)
      button.disabled = this.inputTarget.disabled || !range || !this.rangeAvailable(range)
      button.setAttribute("aria-pressed", String(Boolean(range) && range.map(toIso).join() === current))
    }
  }

  renderSummary() {
    if (this.hasSummaryTarget) this.summaryTarget.textContent = this.summaryText()
  }

  summaryText() {
    const copy = labels(this.localeValue)
    const plural = (key, count) => (count === 1 ? copy[key] : copy[key.replace("_", "s_")].replace("%{count}", count))
    if (this.multipleMode) return plural("date_count", this.dates.length)
    const [start, end] = this.shownRange()
    if (!start || (this.pendingStart && toIso(start) === toIso(end))) return this.pendingStart ? copy.choose_end : ""
    return plural("day_count", daysBetween(start, end) + 1)
  }

  tabbableIso(visible) {
    for (const date of [this.pendingStart, ...this.dates, this.todayDate()].filter(Boolean)) {
      if (this.dateVisible(date) && !this.restricted(date)) return toIso(date)
    }
    for (const parts of visible) {
      const first = partsToGregorian({ ...parts, day: 1 }, this.calendarValue)
      const count = monthLength(parts.year, parts.month, this.calendarValue)
      const date = nextAvailableDate(addDays(first, -1), 1, candidate => this.restricted(candidate), count)
      if (date) return toIso(date)
    }
    return ""
  }

  numeral(number) {
    return this.ethiopicNumeralsValue ? encodeEthiopicInteger(number) : String(number)
  }

  announceView() {
    if (this.picker) {
      const { start, end } = this.yearPage()
      this.announce(this.picker.unit === "years" ? `${start} – ${end}` : String(this.picker.year))
    } else {
      this.announce(this.visibleParts().map(parts => monthYearLabel(parts, this.calendarValue, this.localeValue)).join(" – "))
    }
  }

  announce(message) {
    if (this.hasStatusTarget) this.statusTarget.textContent = message
  }

  // State

  commit(dates) {
    const previous = this.selectedValue
    this.dates = dates
    this.writeCanonical()
    if (dates.length) this.ensureVisible(dates[0])
    this.setInputText(dates.length ? this.formatSelection() : "")
    this.setValidity("")
    this.dispatchChanges()
    if (this.selectedValue !== previous) this.dispatchSelection()
    this.render()
  }

  resetSelection() {
    this.dates = []
    this.pendingStart = null
    this.time = this.defaultTimeValue
    this.writeCanonical()
    this.setValidity("")
  }

  // Writes the submitted Gregorian values to the hidden inputs.
  writeCanonical() {
    const values = this.dates.map(date => this.canonicalValue(date))
    this.selectedValue = values.join(",")
    if (this.multipleMode) {
      const [blank, ...inputs] = this.canonicalTargets
      inputs.forEach(input => input.remove())
      blank.after(...values.map(value => {
        const input = blank.cloneNode()
        input.value = value
        return input
      }))
    } else {
      this.canonicalTargets.forEach((target, index) => { target.value = values[index] || "" })
    }
  }

  canonicalValue(date) {
    return this.timeValue ? `${toIso(date)}T${this.time}` : toIso(date)
  }

  sortDates(dates, { unique = true } = {}) {
    const values = dates.map(toIso).sort()
    return (unique ? [...new Set(values)] : values).map(parseIso)
  }

  dispatchChanges() {
    const targets = this.multipleMode ? this.canonicalTargets.slice(0, 1) : this.canonicalTargets
    for (const target of [...targets, this.inputTarget]) {
      target.dispatchEvent(new Event("input", { bubbles: true }))
      target.dispatchEvent(new Event("change", { bubbles: true }))
    }
  }

  // Emits `rails-datepicker:change` with both calendar representations so host
  // controllers do not need to re-implement the conversion.
  dispatchSelection() {
    const formatted = this.dates.length ? this.formatSelection() : ""
    const dates = this.dates.map(date => ({
      iso: toIso(date),
      date,
      gregorian: calendarParts(date, "gregorian"),
      ethiopian: calendarParts(date, "ethiopian")
    }))
    let detail
    if (this.rangeMode) {
      detail = { start: dates[0] || null, end: dates[1] || null, days: dates.length ? daysBetween(this.dates[0], this.dates[1]) + 1 : 0, formatted }
    } else if (this.multipleMode) {
      detail = { dates, formatted }
    } else {
      detail = { ...(dates[0] || { iso: "", date: null, gregorian: null, ethiopian: null }), formatted }
      if (this.timeValue) Object.assign(detail, { time: dates.length ? this.time : "", value: this.selectedValue })
    }
    this.dispatch("change", { detail })
  }

  clearWithoutEvent() {
    const changed = this.dates.length > 0
    this.resetSelection()
    this.renderedText = ""
    if (changed) this.dispatchSelection()
    this.render()
  }

  restricted(date) {
    const iso = toIso(date)
    return this.inputTarget.disabled ||
      (this.hasMinValue && this.minValue !== "" && iso < this.minValue) ||
      (this.hasMaxValue && this.maxValue !== "" && iso > this.maxValue) ||
      this.disabledSet.has(iso)
  }

  // True when an unavailable date falls between two ISO-ordered dates.
  rangeBlocked(start, end) {
    const [first, last] = [toIso(start), toIso(end)]
    for (const iso of this.disabledSet) if (iso >= first && iso <= last) return true
    return false
  }

  rangeAvailable([start, end]) {
    return !this.restricted(start) && !this.restricted(end) && !this.rangeBlocked(start, end)
  }

  minDate() { return this.hasMinValue ? this.safeParseIso(this.minValue) : null }
  maxDate() { return this.hasMaxValue ? this.safeParseIso(this.maxValue) : null }

  // True when any part of the month falls inside min/max.
  monthAvailable({ year, month }) {
    const calendar = this.calendarValue
    const length = monthLength(year, month, calendar)
    if (!length) return false
    const min = this.minDate()
    const max = this.maxDate()
    if (max && toIso(partsToGregorian({ year, month, day: 1 }, calendar)) > toIso(max)) return false
    if (min && toIso(partsToGregorian({ year, month, day: length }, calendar)) < toIso(min)) return false
    return true
  }

  // Keeps the visible month inside min/max so year/month jumps cannot strand
  // the user on a month with no selectable dates.
  clampView() {
    const min = this.minDate()
    const max = this.maxDate()
    if (min && this.viewDate < min) this.viewDate = min
    if (max && this.viewDate > max) this.viewDate = max
    // Fill both panes when the last one would only show months after `max`.
    const parts = this.viewParts()
    const previous = shiftMonth(parts, -1, this.calendarValue)
    if (this.visibleMonths === 2 && !this.monthAvailable(shiftMonth(parts, 1, this.calendarValue)) && this.monthAvailable(previous)) {
      this.viewDate = partsToGregorian(previous, this.calendarValue)
    }
  }

  setValidity(message) {
    this.inputTarget.setCustomValidity(message)
    this.inputTarget.setAttribute("aria-invalid", String(Boolean(message)))
  }

  // Fits the number of months and the preset placement to the available width.
  // Returns true when the number of visible months changed.
  updateLayout() {
    const available = this.inlineValue ? this.element.clientWidth : window.innerWidth - (VIEWPORT_MARGIN * 2)
    const months = this.monthsValue === 2 && available >= MONTH_WIDTH * 2 ? 2 : 1
    const sidebar = this.hasPresetTarget && available >= (MONTH_WIDTH * months) + PRESETS_WIDTH
    this.popoverTarget.classList.toggle("rdp__popover--sidebar", sidebar)
    this.popoverTarget.classList.toggle("rdp__popover--wide", months === 2)
    this.popoverWidth = Math.min(available, (MONTH_WIDTH * months) + (sidebar ? PRESETS_WIDTH : 0))
    const changed = months !== this.visibleMonths
    this.visibleMonths = months
    return changed
  }

  positionPopover() {
    const anchor = this.element.querySelector(".rdp__input-group").getBoundingClientRect()
    const panel = this.popoverTarget
    const margin = VIEWPORT_MARGIN
    const width = this.popoverWidth
    panel.style.width = `${width}px`
    const panelHeight = panel.offsetHeight
    const below = window.innerHeight - anchor.bottom
    const top = below >= panelHeight + margin || below >= anchor.top ? anchor.bottom + margin : anchor.top - panelHeight - margin
    const left = Math.min(Math.max(margin, anchor.left), window.innerWidth - width - margin)
    panel.style.top = `${Math.max(margin, top)}px`
    panel.style.left = `${left}px`
  }

  focusPreferredDay() {
    this.viewTarget.querySelector("[data-rdp-day][tabindex='0']")?.focus()
  }

  focusDate(date) {
    if (this.restricted(date)) return
    if (this.ensureVisible(date)) {
      this.render()
      this.announceView()
    }
    const target = this.viewTarget.querySelector(`[data-iso="${toIso(date)}"]:not(:disabled)`)
    if (!target) return
    for (const day of this.viewTarget.querySelectorAll("[data-rdp-day][tabindex='0']")) day.tabIndex = -1
    target.tabIndex = 0
    target.focus()
  }

  weekStartIndex() { return this.weekStartValue === "monday" ? 1 : 0 }

  safeParseIso(value) {
    try { return value ? parseIso(value) : null } catch (_) { return null }
  }

  todayDate() {
    const now = new Date()
    const date = new Date(0)
    date.setUTCHours(0, 0, 0, 0)
    date.setUTCFullYear(now.getFullYear(), now.getMonth(), now.getDate())
    return date
  }
}

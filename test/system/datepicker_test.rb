# frozen_string_literal: true

require "application_system_test_case"

class DatepickerTest < ApplicationSystemTestCase
  setup do
    skip "set RUN_SYSTEM_TESTS=1 to run browser tests" unless ENV["RUN_SYSTEM_TESTS"] == "1"
    visit datepicker_path
  end

  test "switches calendars without changing the canonical date" do
    picker = find("[data-controller='rails-datepicker']", match: :first)
    canonical = picker.find("[data-rails-datepicker-target='canonical']", visible: :all)
    assert_equal "2023-09-12", canonical.value

    picker.find("[data-rails-datepicker-target='trigger']").click
    picker.find("[data-rails-datepicker-target='calendarSelect']").find("option[value='gregorian']").select_option

    assert_equal "2023-09-12", canonical.value
    assert_equal "2023-09-12", picker.find(".rdp__input").value
    picker.find("[data-rails-datepicker-target='calendarSelect']").find("option[value='ethiopian']").select_option
    assert picker.find("[data-iso='2023-09-12'][aria-selected='true']")
  end

  test "switches all calendar labels between Amharic and English" do
    picker = find(".rdp", match: :first)
    picker.find(".rdp__trigger").click
    picker.find("[data-rails-datepicker-target='localeToggle']").click
    assert_equal "en", picker["lang"]
    assert_equal "Open calendar", picker.find(".rdp__trigger")["aria-label"]
    assert_equal "Today", picker.find("[data-action='rails-datepicker#today']").text
    assert_equal "Meskerem", picker.find(".rdp__title[data-unit='months']").text
    picker.find("[data-rails-datepicker-target='localeToggle']").click
    assert_equal "am", picker["lang"]
    assert_equal "ዛሬ", picker.find("[data-action='rails-datepicker#today']").text
  end

  test "keeps Gregorian results after Ethiopian selection and calendar switching" do
    picker = find(".rdp:has(#gregorian_result)")
    picker.find(".rdp__trigger").click
    width = picker.find(".rdp__popover").evaluate_script("this.getBoundingClientRect().width")
    assert_operator width, :<=, 288
    picker.find("[data-iso='2023-09-14']").click
    assert_equal "2023-09-14", picker.find(".rdp__input").value
    assert_equal "2023-09-14", picker.find("input[type='hidden']", visible: :all).value
    picker.find(".rdp__trigger").click
    picker.find("[data-rails-datepicker-target='calendarSelect']").find("option[value='gregorian']").select_option
    assert_equal "2023-09-14", picker.find(".rdp__input").value
    picker.find(".rdp__input").fill_in(with: "2024-02-29")
    picker.find(".rdp__input").send_keys(:tab)
    assert_equal "2024-02-29", picker.find("input[type='hidden']", visible: :all).value
  end

  test "switches language together with the calendar when linked" do
    picker = find(".rdp:has(#linked_locale)")
    assert_equal "am", picker["lang"]
    picker.find(".rdp__trigger").click
    assert picker.find("[data-rails-datepicker-target='localeToggle']", visible: :hidden)
    assert_equal "ethiopian", picker.find("[data-rails-datepicker-target='calendarSelect']").value

    picker.find("[data-rails-datepicker-target='calendarSelect']").find("option[value='gregorian']").select_option
    assert_equal "en", picker["lang"]
    assert_equal "Today", picker.find("[data-action='rails-datepicker#today']").text
    assert_equal "gregorian", picker.find("[data-rails-datepicker-target='calendarSelect']").value
    assert_equal "Gregorian", picker.find("[data-rails-datepicker-target='calendarSelect'] option:checked").text
    assert_equal "2023-09-12", picker.find("input[type='hidden']", visible: :all).value

    picker.find("[data-rails-datepicker-target='calendarSelect']").find("option[value='ethiopian']").select_option
    assert_equal "am", picker["lang"]
    assert_equal "ዛሬ", picker.find("[data-action='rails-datepicker#today']").text
  end

  test "supports independent instances and disabled dates" do
    pickers = all("[data-controller='rails-datepicker']")
    pickers.first.find("[data-rails-datepicker-target='trigger']").click

    assert pickers.first.find("[data-iso='2023-09-13']", visible: :all).disabled?
    assert pickers.first.find(".rdp__popover", visible: :visible)
    assert pickers[1].find(".rdp__popover", visible: :hidden)
  end

  test "provides keyboard navigation and Escape focus restoration" do
    trigger = find("[data-rails-datepicker-target='trigger']", match: :first)
    trigger.click
    day = find("[data-rdp-day]:not([disabled])", match: :first)
    day.send_keys(:arrow_right)
    assert_selector "[data-rdp-day]:focus"
    page.send_keys(:escape)

    assert_equal trigger, page.evaluate_script("document.activeElement")
  end

  test "reconnects once after a Turbo Frame replacement and renders dark inline mode" do
    click_link "Replace frame"

    within("turbo-frame#datepicker_frame") do
      assert_selector ".rdp--dark.rdp--inline", count: 1
      assert_selector ".rdp__popover:not([hidden])", count: 1
      find(".rdp__day:not(.rdp__day--empty):not([disabled])", match: :first).click
      assert_selector "input[type='hidden'][value]:not([value=''])", visible: :all, count: 1
    end
  end

  test "strictly validates manual input and respects range restrictions" do
    input = find(".rdp__input", match: :first)
    input.fill_in(with: "2016-1-1")
    input.send_keys(:tab)
    assert_equal "true", input["aria-invalid"]

    input.fill_in(with: "2016-01-01")
    input.send_keys(:tab)
    assert_equal "false", input["aria-invalid"]
  end

  test "drills down from years to months to days" do
    picker = find(".rdp", match: :first)
    picker.find(".rdp__trigger").click
    picker.find(".rdp__title[data-unit='years']").click
    assert_equal "2016", page.evaluate_script("document.activeElement.textContent")
    # min and max (2020-2030) limit the Ethiopian years offered.
    assert_equal ("2016".."2023").to_a, picker.all("[data-cell]").map(&:text)
    page.send_keys(:arrow_right, :enter)
    assert_equal 13, picker.all("[data-cell]").size
    page.send_keys(:escape)
    picker.find(".rdp__title[data-unit='months']").click
    picker.find("[data-cell='13']").click
    assert_equal ["ጳጉሜን", "2016"], picker.all(".rdp__title").map(&:text)
    assert_equal 5, picker.all("[data-rdp-day]").size
    assert_equal "2023-09-12", picker.find("input[type='hidden']", visible: :all).value
  end

  test "selects a range in either order and previews it" do
    picker = open_mode("student_starts_on")
    assert_selector ".rdp__month", count: 1
    picker.find("[data-iso='2023-09-10']").click
    assert_equal %w[2023-09-14 2023-09-20], canonical_values(picker)
    assert_equal "Choose an end date", picker.find(".rdp__summary").text
    picker.find("[data-iso='2023-09-07']").hover
    assert_equal 2, picker.all(".rdp__day--in-range").size
    picker.find("[data-iso='2023-09-07']").click

    assert_equal %w[2023-09-07 2023-09-10], canonical_values(picker)
    assert_equal "2023-09-07 – 2023-09-10", picker.find(".rdp__input").value
    assert picker.find(".rdp__popover", visible: :hidden)
  end

  test "keeps the committed range when closed midway and never spans disabled dates" do
    picker = open_mode("student_starts_on")
    picker.find("[data-iso='2023-09-25']").click
    picker.find("[data-iso='2023-09-28']").click
    assert_equal "Choose an end date", picker.find(".rdp__summary").text
    assert_equal ["2023-09-28"], picker.all("[aria-selected='true']").map { |day| day["data-iso"] }
    page.send_keys(:escape)
    assert_equal %w[2023-09-14 2023-09-20], canonical_values(picker)

    input = picker.find(".rdp__input")
    input.fill_in(with: "2023-09-25 – 2023-09-28")
    input.send_keys(:tab)
    assert_equal "This date is unavailable", input.evaluate_script("this.validationMessage")
    input.fill_in(with: "2023-09-25")
    input.send_keys(:tab)
    assert_equal "Choose a start and an end date", input.evaluate_script("this.validationMessage")
    input.fill_in(with: "2023-10-05 - 2023-10-01")
    input.send_keys(:tab)
    assert_equal %w[2023-10-01 2023-10-05], canonical_values(picker)
  end

  test "applies presets" do
    picker = open_mode("student_starts_on")
    picker.find(".rdp__preset", text: "First term").click
    assert_equal %w[2023-09-12 2023-09-22], canonical_values(picker)
    picker.find(".rdp__trigger").click
    assert_equal "true", picker.find(".rdp__preset", text: "First term")["aria-pressed"]
  end

  test "shows two months and the preset sidebar when there is room" do
    page.current_window.resize_to(1100, 900)
    picker = open_mode("student_starts_on")
    assert_selector ".rdp__popover--sidebar .rdp__month", count: 2
    assert_equal %w[September 2023 October 2023], picker.all(".rdp__title").map(&:text)
    picker.find("[data-iso='2023-10-31']").click
    page.send_keys(:arrow_right)
    assert_equal "2023-11-01", page.evaluate_script("document.activeElement.dataset.iso")
    assert_equal %w[October 2023 November 2023], picker.all(".rdp__title").map(&:text)
    # Choosing a month from the second pane keeps it in the second pane.
    picker.all(".rdp__title[data-unit='months']").last.click
    picker.find("[data-cell='3']").click
    assert_equal %w[February 2023 March 2023], picker.all(".rdp__title").map(&:text)
  ensure
    page.current_window.resize_to(375, 812)
  end

  test "combines a date with an Ethiopian clock time" do
    picker = open_mode("student_appointment_at")
    input = picker.find(".rdp__input")
    assert_equal "2016-01-01 8:37 afternoon", input.value
    assert_equal "37", picker.find("[data-rails-datepicker-target='minuteSelect']").value

    picker.find("[data-iso='2023-09-14']").click
    assert_equal ["2023-09-14T14:37"], canonical_values(picker)
    picker.find("[data-rails-datepicker-target='hourSelect']").find("option", text: "1 morning").select_option
    picker.find("[data-rails-datepicker-target='minuteSelect']").find("option[value='15']").select_option
    assert_equal ["2023-09-14T07:15"], canonical_values(picker)
    picker.find("[data-rails-datepicker-target='localeToggle']").click
    assert_equal "2016-01-03 1:15 ጠዋት", input.value
    picker.find(".rdp__done").click
    assert picker.find(".rdp__popover", visible: :hidden)

    input.fill_in(with: "2016-01-05 2:00 ማታ")
    input.send_keys(:tab)
    assert_equal ["2023-09-16T20:00"], canonical_values(picker)
  end

  test "toggles multiple dates and submits them all" do
    picker = open_mode("student_session_dates")
    picker.find("[data-iso='2023-09-13']").click
    picker.find("[data-iso='2023-09-15']").click
    assert_equal "2023-09-15", page.evaluate_script("document.activeElement.dataset.iso")
    assert_equal ["", "2023-09-12", "2023-09-13"], canonical_values(picker)
    assert_equal "2023-09-12, 2023-09-13", picker.find(".rdp__input").value
    assert_equal "2 dates", picker.find(".rdp__summary").text
    picker.find("[data-action='rails-datepicker#clear']").click
    assert_equal [""], canonical_values(picker)
  end

  private

  def open_mode(id)
    visit "/datepicker/modes"
    find(".rdp:has(##{id})").tap { |picker| picker.find(".rdp__trigger").click }
  end

  def canonical_values(picker)
    picker.all("[data-rails-datepicker-target='canonical']", visible: :all).map(&:value)
  end
end

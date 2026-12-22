# frozen_string_literal: true

require "test_helper"

class FormHelperTest < ActionView::TestCase
  include RailsDatepicker::FormHelper

  test "preserves field attributes and nested names" do
    student = Student.new(birth_date: Date.new(2023, 9, 12))
    html = form_for(student, url: "/") do |form|
      form.fields_for(:profile) do |nested|
        nested.datepicker_field(:birth_date, required: true, disabled: true, class: "custom")
      end
    end

    assert_includes html, 'name="student[profile][birth_date]"'
    assert_includes html, "required=\"required\""
    assert_includes html, "disabled=\"disabled\""
    assert_includes html, "custom"
  end

  test "calendar switching data keeps canonical value" do
    student = Student.new(birth_date: Date.new(2023, 9, 12))
    html = rails_datepicker_field(:student, :birth_date, object: student, calendar: :ethiopian)

    assert_includes html, 'value="2023-09-12"'
    assert_includes html, 'value="2016-01-01"'
  end

  test "displays Gregorian results when choosing from the Ethiopian calendar" do
    html = rails_datepicker_field(:student, :birth_date,
      object: Student.new(birth_date: Date.new(2023, 9, 12)),
      calendar: :ethiopian, display_calendar: :gregorian)
    fragment = Nokogiri::HTML.fragment(html)
    assert_equal "2023-09-12", fragment.at_css(".rdp__input")["value"]
    assert_equal "gregorian", fragment.at_css(".rdp")["data-rails-datepicker-display-calendar-value"]
    assert fragment.at_css("[data-action='rails-datepicker#switchLocale']")
  end

  test "uses the field locale and preserves custom accessibility attributes" do
    student = Student.new
    student.errors.add(:birth_date, "is invalid")
    html = rails_datepicker_field(
      :student,
      :birth_date,
      object: student,
      locale: :am,
      aria: { label: "Birth date", describedby: "birth_date_hint" },
      data: { action: "focus->hint#show" }
    )
    fragment = Nokogiri::HTML.fragment(html)
    wrapper = fragment.at_css("[data-controller='rails-datepicker']")
    input = fragment.at_css("input.rdp__input")

    assert_equal "am", wrapper["lang"]
    assert_equal "Birth date", input["aria-label"]
    assert_equal "birth_date_hint student_birth_date_error", input["aria-describedby"]
    assert_includes input["data-action"], "focus->hint#show"
    assert_equal "ቀን መቁጠሪያ ክፈት", fragment.at_css(".rdp__trigger")["aria-label"]
    assert_equal "ዛሬ", fragment.at_css(".rdp__footer-button").text
  end

  test "disables every interactive control in a disabled inline picker" do
    html = rails_datepicker_field(
      :student,
      :birth_date,
      object: Student.new,
      inline: true,
      disabled: true
    )
    fragment = Nokogiri::HTML.fragment(html)
    controls = fragment.css(".rdp__popover button, .rdp__popover select")

    assert controls.any?
    assert controls.all? { |control| control.key?("disabled") }
  end

  test "renders navigation targets, a live region, and the calendar view" do
    html = rails_datepicker_field(:student, :birth_date, object: Student.new)
    fragment = Nokogiri::HTML.fragment(html)

    assert fragment.at_css(".rdp__nav[data-rails-datepicker-target='previousButton']")
    assert fragment.at_css(".rdp__nav[data-rails-datepicker-target='nextButton']")
    assert fragment.at_css("[data-rails-datepicker-target='todayButton']")
    assert_equal "polite", fragment.at_css("[data-rails-datepicker-target='status']")["aria-live"]
    assert fragment.at_css("[data-rails-datepicker-target='titles']")
    assert fragment.at_css("[data-rails-datepicker-target='view']")
    assert_includes fragment.at_css(".rdp")["data-action"], "focusout->rails-datepicker#focusOut"
    assert_includes fragment.at_css(".rdp__input")["data-action"], "click->rails-datepicker#inputClick"
  end

  test "renders a calendar dropdown and derives the locale from the calendar when linked" do
    html = rails_datepicker_field(:student, :birth_date, object: Student.new, calendar: :gregorian, locale: :am, locale_follows_calendar: true)
    fragment = Nokogiri::HTML.fragment(html)
    picker = fragment.at_css(".rdp")

    assert_equal "en", picker["lang"]
    assert_equal "true", picker["data-rails-datepicker-locale-follows-calendar-value"]
    assert_equal "en", picker["data-rails-datepicker-locale-value"]
    assert fragment.at_css(".rdp__locale-toggle").key?("hidden")
    select = fragment.at_css("select[data-rails-datepicker-target='calendarSelect']")
    assert_equal %w[ethiopian gregorian], select.css("option").map { |option| option["value"] }
    assert_equal %w[Ethiopian Gregorian], select.css("option").map(&:text)
    assert_equal "gregorian", select.at_css("option[selected]")["value"]
    assert_equal "Calendar", select["aria-label"]

    unlinked = Nokogiri::HTML.fragment(rails_datepicker_field(:student, :birth_date, object: Student.new, calendar: :gregorian, locale: :am))
    assert_equal "am", unlinked.at_css(".rdp")["lang"]
    refute unlinked.at_css(".rdp__locale-toggle").key?("hidden")
  end

  test "dual dates follow configuration unless overridden per field" do
    default = Nokogiri::HTML.fragment(rails_datepicker_field(:student, :birth_date, object: Student.new))
    assert_equal "false", default.at_css(".rdp")["data-rails-datepicker-dual-dates-value"]

    RailsDatepicker.configuration.dual_dates = true
    configured = Nokogiri::HTML.fragment(rails_datepicker_field(:student, :birth_date, object: Student.new))
    overridden = Nokogiri::HTML.fragment(rails_datepicker_field(:student, :birth_date, object: Student.new, dual_dates: false))
    assert_equal "true", configured.at_css(".rdp")["data-rails-datepicker-dual-dates-value"]
    assert_equal "false", overridden.at_css(".rdp")["data-rails-datepicker-dual-dates-value"]
  ensure
    RailsDatepicker.configuration.dual_dates = false
  end

  test "range field submits both attributes from one visible input" do
    student = Student.new(starts_on: Date.new(2023, 9, 14), ends_on: Date.new(2023, 9, 20))
    student.errors.add(:ends_on, "is too late")
    fragment = Nokogiri::HTML.fragment(rails_datepicker_range_field(:student, :starts_on, :ends_on, object: student, calendar: :gregorian))
    canonical = fragment.css("input[type='hidden']")

    assert_equal %w[student[starts_on] student[ends_on]], canonical.map { |input| input["name"] }
    assert_equal %w[2023-09-14 2023-09-20], canonical.map { |input| input["value"] }
    assert_equal "2023-09-14 – 2023-09-20", fragment.at_css("input.rdp__input")["value"]
    assert_equal "range", fragment.at_css(".rdp")["data-rails-datepicker-mode-value"]
    assert_equal "2", fragment.at_css(".rdp")["data-rails-datepicker-months-value"]
    assert_equal "is too late", fragment.at_css(".rdp__error").text
    assert_empty fragment.css(".rdp__preset")
  end

  test "range presets accept names and custom ranges" do
    html = rails_datepicker_range_field(:student, :starts_on, :ends_on, object: Student.new, locale: :en,
      presets: [:last_7_days, { "Term <1>" => Date.new(2024, 1, 1)...Date.new(2024, 2, 1) }])
    named, custom = Nokogiri::HTML.fragment(html).css(".rdp__preset")

    assert_equal ["Last 7 days", "last_7_days"], [named.text, named["data-preset"]]
    assert_equal ["Term <1>", "2024-01-01", "2024-01-31"], [custom.text, custom["data-start"], custom["data-end"]]

    defaults = Nokogiri::HTML.fragment(rails_datepicker_range_field(:student, :starts_on, :ends_on, object: Student.new, presets: true))
    assert_equal RailsDatepicker::FormHelper::DEFAULT_PRESETS.map(&:to_s), defaults.css(".rdp__preset").map { |button| button["data-preset"] }
  end

  test "multiple field submits a sorted array with a blank entry" do
    student = Student.new(session_dates: %w[2023-09-15 2023-09-12])
    fragment = Nokogiri::HTML.fragment(rails_datepicker_field(:student, :session_dates, object: student, multiple: true, calendar: :gregorian))
    canonical = fragment.css("input[type='hidden']")

    assert_equal ["student[session_dates][]"], canonical.map { |input| input["name"] }.uniq
    assert_equal ["", "2023-09-12", "2023-09-15"], canonical.map { |input| input["value"].to_s }
    assert_equal "2023-09-12, 2023-09-15", fragment.at_css("input.rdp__input")["value"]
  end

  test "time field keeps the value's own zone and formats the configured clock" do
    student = Student.new(appointment_at: Time.utc(2023, 9, 12, 14, 37))
    render = lambda do |object = student, **options|
      Nokogiri::HTML.fragment(rails_datepicker_field(:student, :appointment_at, object: object, time: true, locale: :en, **options))
    end

    assert_equal "2023-09-12T14:37", render.call.at_css("input[type='hidden']")["value"]
    assert_equal "2016-01-01 14:37", render.call.at_css("input.rdp__input")["value"]
    assert_equal "2016-01-01 2:37 PM", render.call(time_format: :h12).at_css("input.rdp__input")["value"]
    assert_equal "2016-01-01 8:37 afternoon", render.call(time_format: :ethiopian).at_css("input.rdp__input")["value"]
    assert_equal "2023-09-12T09:00", render.call(value: Date.new(2023, 9, 12), default_time: "09:00").at_css("input[type='hidden']")["value"]
    Time.use_zone("Africa/Addis_Ababa") do
      zoned = Student.new(appointment_at: "2023-09-12T01:30")
      assert_equal "2023-09-12T01:30", render.call(zoned).at_css("input[type='hidden']")["value"]
    end
  end

  test "rejects option combinations that cannot work" do
    [
      -> { rails_datepicker_field(:student, :birth_date, object: Student.new, time: true, multiple: true) },
      -> { rails_datepicker_field(:student, :birth_date, object: Student.new, presets: true) },
      -> { rails_datepicker_field(:student, :birth_date, object: Student.new, time: true, time_step: 7) },
      -> { rails_datepicker_field(:student, :birth_date, object: Student.new, time: true, default_time: "9am") },
      -> { rails_datepicker_range_field(:student, :starts_on, :ends_on, object: Student.new, time: true) },
      -> { rails_datepicker_range_field(:student, :starts_on, :ends_on, object: Student.new, months: 3) },
      -> { rails_datepicker_range_field(:student, :starts_on, :ends_on, object: Student.new, presets: [:someday]) }
    ].each { |field| assert_raises(ArgumentError, &field) }
  end
end

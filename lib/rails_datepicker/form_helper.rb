# frozen_string_literal: true

require "json"

module RailsDatepicker
  module FormHelper
    FIELD_OPTIONS = %i[
      calendar display_calendar locale date_format format theme week_start ethiopic_numerals
      dual_dates locale_follows_calendar inline min max disabled_dates readonly years_before years_after
      multiple time time_format time_step default_time months presets
    ].freeze

    DEFAULT_PRESETS = %i[today yesterday last_7_days last_30_days this_month last_month this_year].freeze
    PRESETS = (DEFAULT_PRESETS + %i[next_month next_7_days next_30_days]).freeze

    def rails_datepicker_field(object_name, method, options = {})
      object = options.delete(:object) || rails_datepicker_object_for(object_name)
      builder = ActionView::Helpers::FormBuilder.new(object_name, object, self, {})
      builder.datepicker_field(method, options)
    end

    def rails_datepicker_range_field(object_name, start_method, end_method, options = {})
      object = options.delete(:object) || rails_datepicker_object_for(object_name)
      builder = ActionView::Helpers::FormBuilder.new(object_name, object, self, {})
      builder.datepicker_range_field(start_method, end_method, options)
    end

    private

    def rails_datepicker_object_for(object_name)
      root = object_name.to_s.sub(/\[.*\]\z/, "")
      instance_variable_get("@#{root}")
    end
  end

  module FormBuilder
    def datepicker_field(method, options = {})
      config = RailsDatepicker.configuration
      mode = options.delete(:multiple) ? :multiple : :single
      picker = extract_picker_options(options, config, mode)
      html_options = options.dup
      value = html_options.key?(:value) ? html_options.delete(:value) : object&.public_send(method)
      values = if mode == :multiple
        Array(value).map { |date| canonical_iso(date) }.reject(&:empty?).uniq.sort
      else
        [picker[:time] ? canonical_datetime(value, picker[:default_time]) : canonical_iso(value)]
      end

      render_datepicker(method, picker, html_options, values, picker_errors(method)) do |base_id, disabled|
        if mode == :multiple
          multiple_canonical_fields(method, values, disabled)
        else
          canonical_field(method, values.first, "#{base_id}_gregorian", disabled)
        end
      end
    end

    # One visible field that submits two date attributes.
    def datepicker_range_field(start_method, end_method, options = {})
      picker = extract_picker_options(options, RailsDatepicker.configuration, :range)
      html_options = options.dup
      supplied = html_options.delete(:value)
      first, last = if supplied.is_a?(Range)
        range_endpoints(supplied)
      elsif supplied
        Array(supplied)
      else
        [object&.public_send(start_method), object&.public_send(end_method)]
      end
      values = [canonical_iso(first), canonical_iso(last)]
      errors = (picker_errors(start_method) + picker_errors(end_method)).uniq

      render_datepicker(start_method, picker, html_options, values, errors) do |base_id, disabled|
        @template.safe_join([
          canonical_field(start_method, values.first, "#{base_id}_gregorian", disabled),
          canonical_field(end_method, values.last, "#{base_id}_end_gregorian", disabled)
        ])
      end
    end

    private

    def picker_errors(method)
      object.respond_to?(:errors) ? object.errors[method] : []
    end

    # Yields the base id and disabled state for the hidden inputs that carry the
    # submitted Gregorian values; everything visible is shared by all modes.
    def render_datepicker(method, picker, html_options, values, errors)
      base_id = html_options.delete(:id) || field_id(method)
      disabled = html_options[:disabled]
      readonly = picker[:readonly] || html_options.delete(:readonly)
      aria_options = html_options.delete(:aria)
      invalid = errors.any?
      wrapper_classes = ["rdp", "rdp--#{picker[:theme]}", "rdp--#{picker[:mode]}", ("rdp--inline" if picker[:inline])].compact.join(" ")

      @template.content_tag(:div, class: wrapper_classes, lang: picker[:locale], data: stimulus_data(picker, values)) do
        canonical = yield(base_id, disabled)
        visible_options = html_options.merge(
          id: base_id,
          name: nil,
          value: display_values(values, picker),
          readonly: readonly,
          autocomplete: "off",
          # Numeric keypads lack the separators and period names other modes need.
          inputmode: picker[:mode] == :single && !picker[:time] ? "numeric" : "text",
          role: "combobox",
          aria: input_aria(base_id, picker, invalid, aria_options),
          class: ["rdp__input", html_options[:class]].compact.join(" "),
          data: merge_data(html_options[:data],
            rails_datepicker_target: "input",
            action: "input->rails-datepicker#input blur->rails-datepicker#validate keydown->rails-datepicker#inputKeydown click->rails-datepicker#inputClick")
        )
        input = text_field(method, visible_options)
        trigger = picker[:inline] ? nil : calendar_trigger(base_id, disabled, picker[:locale])
        input_group = @template.content_tag(:div, @template.safe_join([input, trigger].compact), class: "rdp__input-group")
        panel = calendar_panel(base_id, picker, disabled)
        error = if invalid
          @template.content_tag(:p, errors.to_sentence, id: "#{base_id}_error", class: "rdp__error", role: "alert")
        end

        @template.safe_join([canonical, input_group, panel, error].compact)
      end
    end

    def canonical_field(method, value, id, disabled)
      hidden_field(method, id: id, value: value, disabled: disabled, data: { rails_datepicker_target: "canonical" })
    end

    # The leading blank input submits an empty list when every date is removed,
    # and is the template the controller clones for each selected date.
    def multiple_canonical_fields(method, values, disabled)
      name = field_name(method, multiple: true)
      @template.safe_join(["", *values].map do |value|
        @template.hidden_field_tag(name, value, id: nil, disabled: disabled, data: { rails_datepicker_target: "canonical" })
      end)
    end

    def extract_picker_options(options, config, mode)
      raise ArgumentError, "multiple is not supported by a range field" if mode == :range && options.delete(:multiple)

      time = !!options.delete(:time)
      raise ArgumentError, "time is only supported by single-date fields" if time && mode != :single

      presets = preset_options(options.delete(:presets))
      raise ArgumentError, "presets are only supported by range fields" if presets.any? && mode != :range

      months = Integer(options.delete(:months) || (mode == :range ? 2 : 1))
      raise ArgumentError, "months must be 1 or 2" unless months.between?(1, 2)

      time_step = Integer(options.delete(:time_step) || 5)
      raise ArgumentError, "time_step must divide 60 evenly" unless time_step.positive? && (60 % time_step).zero?

      default_time = (options.delete(:default_time) || "00:00").to_s
      raise ArgumentError, "default_time must use HH:MM" unless default_time.match?(/\A([01]\d|2[0-3]):[0-5]\d\z/)

      date_format = options.delete(:date_format) || options.delete(:format) || config.date_format
      validate_date_format!(date_format)
      min = constraint_iso(options.delete(:min), :min)
      max = constraint_iso(options.delete(:max), :max)
      raise ArgumentError, "min must not be after max" if !min.empty? && !max.empty? && min > max
      years_before = Integer(options.delete(:years_before) || 100)
      years_after = Integer(options.delete(:years_after) || 20)
      raise ArgumentError, "year ranges must be non-negative" if years_before.negative? || years_after.negative?

      calendar = picker_enum!(:calendar, options.delete(:calendar) || config.default_calendar, Configuration::CALENDARS)
      locale_follows_calendar = options.key?(:locale_follows_calendar) ? !!options.delete(:locale_follows_calendar) : config.locale_follows_calendar
      requested_locale = options.delete(:locale) || config.default_locale
      locale = locale_follows_calendar ? locale_for_calendar(calendar) : picker_enum!(:locale, requested_locale, Configuration::LOCALES)
      {
        mode: mode,
        time: time,
        time_format: picker_enum!(:time_format, options.delete(:time_format) || config.time_format, Configuration::TIME_FORMATS),
        time_step: time_step,
        default_time: default_time,
        months: months,
        presets: presets,
        calendar: calendar,
        display_calendar: (picker_enum!(:display_calendar, options.delete(:display_calendar), Configuration::CALENDARS) if options[:display_calendar]),
        locale: locale,
        locale_follows_calendar: locale_follows_calendar,
        date_format: date_format,
        theme: picker_enum!(:theme, options.delete(:theme) || config.theme, Configuration::THEMES),
        week_start: picker_enum!(:week_start, options.delete(:week_start) || config.week_start, Configuration::WEEK_STARTS),
        ethiopic_numerals: !!options.delete(:ethiopic_numerals),
        dual_dates: options.key?(:dual_dates) ? !!options.delete(:dual_dates) : config.dual_dates,
        inline: !!options.delete(:inline),
        min: min,
        max: max,
        disabled_dates: Array(options.delete(:disabled_dates)).map { |date| constraint_iso(date, :disabled_dates) },
        readonly: !!options.delete(:readonly),
        years_before: years_before,
        years_after: years_after
      }
    end

    # Normalizes presets to [{ name: }] or [{ label:, start:, end: }] entries.
    # Accepts true, preset names, and { "Label" => start..end } hashes.
    def preset_options(presets)
      presets = FormHelper::DEFAULT_PRESETS if presets == true
      entries = presets.is_a?(Hash) ? [presets] : Array(presets || nil)
      entries.flat_map do |entry|
        next entry.map { |label, range| custom_preset(label, range) } if entry.is_a?(Hash)

        { name: picker_enum!(:preset, entry, FormHelper::PRESETS) }
      end
    end

    def custom_preset(label, range)
      first, last = range.is_a?(Range) ? range_endpoints(range) : Array(range)
      first = constraint_iso(first, :preset)
      last = constraint_iso(last, :preset)
      raise ArgumentError, "preset #{label.inspect} needs a start and an end date" if first.empty? || last.empty?
      raise ArgumentError, "preset #{label.inspect} must not end before it starts" if first > last

      { label: label.to_s, start: first, end: last }
    end

    def range_endpoints(range)
      return [range.begin, range.end] unless range.exclude_end? && range.end

      [range.begin, range.end.to_date - 1]
    end

    def validate_date_format!(format)
      tokens = format.to_s.scan(/YYYY|MM|DD/)
      return if tokens.length == 3 && tokens.uniq.length == 3

      raise ArgumentError, "date_format must contain YYYY, MM, and DD exactly once"
    end

    def constraint_iso(value, name)
      return "" if value.nil? || value == ""

      result = canonical_iso(value)
      RailsDatepicker::Calendar.parse_iso(result).strftime("%Y-%m-%d")
    rescue RailsDatepicker::Calendar::InvalidDate
      raise ArgumentError, "#{name} must be a Gregorian date or YYYY-MM-DD value"
    end

    def picker_enum!(name, value, allowed)
      normalized = value.to_sym
      return normalized if allowed.include?(normalized)

      raise ArgumentError, "invalid #{name}: #{value.inspect}; expected one of #{allowed.join(', ')}"
    end

    def stimulus_data(picker, values)
      {
        controller: "rails-datepicker",
        action: "focusout->rails-datepicker#focusOut",
        rails_datepicker_mode_value: picker[:mode],
        rails_datepicker_months_value: picker[:months],
        rails_datepicker_time_value: picker[:time],
        rails_datepicker_time_format_value: picker[:time_format],
        rails_datepicker_time_step_value: picker[:time_step],
        rails_datepicker_default_time_value: picker[:default_time],
        rails_datepicker_calendar_value: picker[:calendar],
        rails_datepicker_display_calendar_value: picker[:display_calendar],
        rails_datepicker_locale_value: picker[:locale],
        rails_datepicker_format_value: picker[:date_format],
        rails_datepicker_theme_value: picker[:theme],
        rails_datepicker_week_start_value: picker[:week_start],
        rails_datepicker_ethiopic_numerals_value: picker[:ethiopic_numerals],
        rails_datepicker_dual_dates_value: picker[:dual_dates],
        rails_datepicker_locale_follows_calendar_value: picker[:locale_follows_calendar],
        rails_datepicker_inline_value: picker[:inline],
        rails_datepicker_min_value: picker[:min].to_s,
        rails_datepicker_max_value: picker[:max].to_s,
        rails_datepicker_disabled_dates_value: picker[:disabled_dates].to_json,
        rails_datepicker_years_before_value: picker[:years_before],
        rails_datepicker_years_after_value: picker[:years_after],
        rails_datepicker_selected_value: values.reject(&:empty?).join(",")
      }
    end

    def calendar_trigger(base_id, disabled, locale)
      @template.button_tag(
        type: "button",
        class: "rdp__trigger",
        disabled: disabled,
        aria: { label: translate("open_calendar", locale), controls: "#{base_id}_calendar" },
        data: { rails_datepicker_label: "open_calendar", rails_datepicker_target: "trigger", action: "rails-datepicker#toggle" }
      ) do
        @template.content_tag(:svg, class: "rdp__icon", viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", aria: { hidden: "true" }) do
          @template.safe_join([
            @template.tag.path(d: "M8 2v4M16 2v4M3 10h18", "stroke-width": 2, "stroke-linecap": "round"),
            @template.tag.rect(x: 3, y: 5, width: 18, height: 16, rx: 2, "stroke-width": 2)
          ])
        end
      end
    end

    def calendar_panel(base_id, picker, disabled)
      locale = picker[:locale]
      label = { single: "choose_date", range: "choose_range", multiple: "choose_dates" }.fetch(picker[:mode])
      @template.content_tag(:div,
        id: "#{base_id}_calendar",
        class: "rdp__popover",
        hidden: !picker[:inline],
        role: "dialog",
        aria: { modal: "false", label: translate(label, locale) },
        data: {
          rails_datepicker_label: label,
          rails_datepicker_target: "popover",
          action: "keydown->rails-datepicker#calendarKeydown pointerover->rails-datepicker#previewRange focusin->rails-datepicker#previewRange"
        }) do
        @template.safe_join([
          (preset_list(picker, disabled) if picker[:presets].any?),
          @template.content_tag(:div, class: "rdp__main") do
            @template.safe_join([
              calendar_header(locale, disabled),
              # The month panes and the month/year pickers are rendered by the controller.
              @template.content_tag(:div, "", class: "rdp__view", data: { rails_datepicker_target: "view" }),
              @template.content_tag(:div, "", class: "rdp__sr-only", role: "status", aria: { live: "polite" }, data: { rails_datepicker_target: "status" }),
              (time_controls(locale, disabled) if picker[:time]),
              calendar_footer(picker, disabled)
            ].compact)
          end
        ].compact)
      end
    end

    def preset_list(picker, disabled)
      locale = picker[:locale]
      @template.content_tag(:div, class: "rdp__presets", role: "group", aria: { label: translate("presets", locale) }, data: { rails_datepicker_label: "presets" }) do
        @template.safe_join(picker[:presets].map do |preset|
          data = { rails_datepicker_target: "preset", action: "rails-datepicker#applyPreset" }
          if preset[:name]
            key = "preset_#{preset[:name]}"
            data.merge!(preset: preset[:name], rails_datepicker_text: key)
          else
            data.merge!(start: preset[:start], end: preset[:end])
          end
          @template.button_tag(preset[:label] || translate(key, locale), type: "button", class: "rdp__preset", disabled: disabled, data: data)
        end)
      end
    end

    def calendar_header(locale, disabled)
      @template.content_tag(:div, class: "rdp__header") do
        @template.safe_join([
          nav_button("previous_month", "previous", "m15 6-6 6 6 6", locale, disabled, "previousButton"),
          @template.content_tag(:div, "", class: "rdp__titles", data: { rails_datepicker_target: "titles" }),
          nav_button("next_month", "next", "m9 6 6 6-6 6", locale, disabled, "nextButton")
        ])
      end
    end

    def time_controls(locale, disabled)
      @template.content_tag(:div, class: "rdp__time") do
        @template.safe_join([
          @template.content_tag(:span, translate("time", locale), class: "rdp__time-label", data: { rails_datepicker_text: "time" }),
          picker_time_select("hour", "hourSelect", locale, disabled),
          @template.content_tag(:span, ":", class: "rdp__time-separator", aria: { hidden: "true" }),
          picker_time_select("minute", "minuteSelect", locale, disabled)
        ])
      end
    end

    def picker_time_select(label, target, locale, disabled)
      @template.select_tag(nil, "", class: "rdp__select", disabled: disabled, aria: { label: translate(label, locale) },
        data: { rails_datepicker_label: label, rails_datepicker_target: target, action: "change->rails-datepicker#selectTime" })
    end

    def calendar_footer(picker, disabled)
      locale = picker[:locale]
      # Range fields close themselves; these modes need an explicit way to finish.
      done = !picker[:inline] && (picker[:time] || picker[:mode] == :multiple)
      @template.content_tag(:div, class: "rdp__footer") do
        @template.safe_join([
          @template.button_tag(translate("today", locale), type: "button", class: "rdp__footer-button", disabled: disabled, data: { rails_datepicker_text: "today", rails_datepicker_target: "todayButton", action: "rails-datepicker#today" }),
          @template.button_tag(translate("clear", locale), type: "button", class: "rdp__footer-button", disabled: disabled, data: { rails_datepicker_text: "clear", action: "rails-datepicker#clear" }),
          (@template.content_tag(:span, "", class: "rdp__summary", data: { rails_datepicker_target: "summary" }) unless picker[:mode] == :single),
          @template.button_tag("", type: "button", class: "rdp__locale-toggle", disabled: disabled, hidden: picker[:locale_follows_calendar],
            data: { rails_datepicker_target: "localeToggle", action: "rails-datepicker#switchLocale" }),
          @template.select_tag(nil, calendar_options(picker[:calendar], locale), class: "rdp__select rdp__calendar-select rdp__calendar-select--#{picker[:calendar]}", disabled: disabled,
            aria: { label: translate("calendar", locale) },
            data: { rails_datepicker_label: "calendar", rails_datepicker_target: "calendarSelect", action: "change->rails-datepicker#selectCalendar" }),
          (@template.button_tag(translate("done", locale), type: "button", class: "rdp__done", disabled: disabled, data: { rails_datepicker_text: "done", action: "rails-datepicker#done" }) if done)
        ].compact)
      end
    end

    def calendar_options(active, locale)
      @template.options_for_select(
        RailsDatepicker::Configuration::CALENDARS.map { |calendar| [translate(calendar, locale), calendar.to_s] },
        active.to_s
      )
    end

    def locale_for_calendar(calendar)
      calendar == :ethiopian ? :am : :en
    end

    def nav_button(label, action, path, locale, disabled, target)
      @template.button_tag(type: "button", class: "rdp__nav", disabled: disabled, aria: { label: translate(label, locale) }, data: { rails_datepicker_label: label, rails_datepicker_target: target, action: "rails-datepicker##{action}" }) do
        @template.content_tag(:svg, class: "rdp__icon", viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", aria: { hidden: "true" }) do
          @template.tag.path(d: path, "stroke-width": 2, "stroke-linecap": "round", "stroke-linejoin": "round")
        end
      end
    end

    def canonical_iso(value)
      return "" if value.nil? || value == ""

      date = value.respond_to?(:to_date) ? value.to_date : RailsDatepicker::Calendar.parse_iso(value)
      date.strftime("%Y-%m-%d")
    rescue RailsDatepicker::Calendar::InvalidDate, Date::Error
      value.to_s
    end

    # "YYYY-MM-DDTHH:MM" in the value's own zone, which Active Record reads back
    # in Time.zone. Dates without a time of day use the field's default time.
    def canonical_datetime(value, default_time)
      return "" if value.nil? || value == ""
      return value.strftime("%Y-%m-%dT%H:%M") if value.respond_to?(:hour)
      return "#{canonical_iso(value)}T#{default_time}" if value.is_a?(Date)

      match = /\A(\d{4,}-\d{2}-\d{2})(?:[T ](\d{2}:\d{2})\S*)?/.match(value.to_s)
      match ? "#{match[1]}T#{match[2] || default_time}" : value.to_s
    end

    def display_values(values, picker)
      separator = if picker[:mode] == :range
        " – "
      else
        picker[:date_format].to_s.include?(",") ? "; " : ", "
      end
      values.reject(&:empty?).map { |value| display_value(value, picker) }.join(separator)
    end

    def display_value(iso_value, picker)
      date_text, time = iso_value.split("T", 2)
      date = RailsDatepicker::Calendar.parse_iso(date_text)
      formatted = if (picker[:display_calendar] || picker[:calendar]) == :ethiopian
        RailsDatepicker::Calendar.format_ethiopian(date, picker[:date_format], numerals: picker[:ethiopic_numerals])
      else
        RailsDatepicker::Calendar.format_gregorian(date, picker[:date_format], numerals: picker[:ethiopic_numerals])
      end
      return formatted unless picker[:time]

      "#{formatted} #{RailsDatepicker::Calendar.format_time(time, picker[:time_format], locale: picker[:locale])}"
    rescue RailsDatepicker::Calendar::InvalidDate
      iso_value
    end

    def input_aria(base_id, picker, invalid, existing)
      supplied = (existing || {}).to_h.transform_keys(&:to_sym)
      describedby = [supplied.delete(:describedby), ("#{base_id}_error" if invalid)].compact.join(" ")
      aria = {
        autocomplete: "none",
        controls: "#{base_id}_calendar",
        expanded: picker[:inline] ? "true" : "false",
        haspopup: "dialog",
        invalid: invalid.to_s
      }.merge(supplied)
      aria[:invalid] = "true" if invalid
      aria[:describedby] = describedby unless describedby.empty?
      aria
    end

    def merge_data(existing, additions)
      (existing || {}).to_h.transform_keys(&:to_sym).merge(additions) do |key, old_value, new_value|
        key.to_sym == :action ? "#{old_value} #{new_value}" : new_value
      end
    end

    def translate(key, locale)
      I18n.t("rails_datepicker.#{key}", locale: locale, default: key.to_s.tr("_", " ").capitalize)
    end
  end
end

# frozen_string_literal: true

return unless defined?(SimpleForm::Inputs::Base)

class RailsDatepickerInput < SimpleForm::Inputs::Base
  PICKER_KEYS = RailsDatepicker::FormHelper::FIELD_OPTIONS

  def input(wrapper_options = nil)
    merged = merge_wrapper_options(input_html_options, wrapper_options)
    picker_options = options.slice(*PICKER_KEYS)
    field_options = picker_options.merge(merged)
    return @builder.datepicker_field(attribute_name, field_options) unless options[:range_end]

    @builder.datepicker_range_field(attribute_name, options[:range_end], field_options)
  end

  def input_type
    :string
  end
end

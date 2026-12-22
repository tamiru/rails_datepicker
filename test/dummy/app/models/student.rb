# frozen_string_literal: true

class Student < ApplicationRecord
  normalizes :session_dates, with: ->(dates) { dates.compact_blank }
  validates :name, presence: true
end

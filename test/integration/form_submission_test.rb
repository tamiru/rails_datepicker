# frozen_string_literal: true

require "test_helper"

class FormSubmissionTest < ActionDispatch::IntegrationTest
  test "submits Gregorian ISO into an Active Record date column" do
    post students_path, params: { student: { name: "Mimi", birth_date: "2023-09-12" } }

    assert_response :success
    assert_equal "2023-09-12", response.body
    assert_equal Date.new(2023, 9, 12), Student.last.birth_date
  end

  test "renders builder and standalone datepickers with canonical names" do
    get new_student_path

    assert_response :success
    assert_select "[data-controller='rails-datepicker']", count: 4
    assert_select "input[type='hidden'][name='student[birth_date]'][value='2023-09-12']", count: 4
    assert_select "input.rdp__input:not([name])", count: 4
  end

  test "submits ranges, date times, and multiple dates into their columns" do
    post students_path, params: { student: {
      name: "Mimi", birth_date: "2023-09-12", starts_on: "2023-09-14", ends_on: "2023-09-20",
      appointment_at: "2023-09-12T14:37", session_dates: ["", "2023-09-12", "2023-09-15"]
    } }

    student = Student.last
    assert_equal [Date.new(2023, 9, 14), Date.new(2023, 9, 20)], [student.starts_on, student.ends_on]
    assert_equal Time.zone.local(2023, 9, 12, 14, 37), student.appointment_at
    assert_equal %w[2023-09-12 2023-09-15], student.session_dates
  end
end

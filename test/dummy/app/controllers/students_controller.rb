# frozen_string_literal: true

class StudentsController < ApplicationController
  def new
    @student = Student.new(birth_date: Date.new(2023, 9, 12))
  end

  def create
    @student = Student.new(student_params)
    if @student.save
      render plain: @student.birth_date.iso8601
    else
      render :new, status: :unprocessable_entity
    end
  end

  def frame
    @student = Student.new(birth_date: Date.new(2024, 1, 1))
    render :frame
  end

  def modes
    @student = Student.new(
      starts_on: Date.new(2023, 9, 14), ends_on: Date.new(2023, 9, 20),
      appointment_at: Time.zone.local(2023, 9, 12, 14, 37),
      session_dates: %w[2023-09-12 2023-09-15]
    )
  end

  private

  def student_params
    params.require(:student).permit(:name, :birth_date, :starts_on, :ends_on, :appointment_at, session_dates: [])
  end
end

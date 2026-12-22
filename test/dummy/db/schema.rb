ActiveRecord::Schema.define(version: 1) do
  create_table :students, force: true do |table|
    table.string :name
    table.date :birth_date
    table.date :starts_on
    table.date :ends_on
    table.datetime :appointment_at
    table.json :session_dates, default: []
    table.timestamps
  end
end

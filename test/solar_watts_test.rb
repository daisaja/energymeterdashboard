require_relative 'test_helper'
require_relative '../jobs/solar_watts'

class SolarWattsTest < Minitest::Test
  def test_solar_split_separates_roof_and_balcony
    result = solar_split(1800.0, 400.0, 144)

    assert_equal(1800.0, result[:roof_w])
    assert_equal(400.0,  result[:balcony_w])
    assert_equal(2200.0, result[:combined_w])
    assert_equal(0.14,   result[:balcony_kwh])
  end

  def test_solar_split_with_zero_values
    result = solar_split(0.0, 0.0, 0)

    assert_equal(0.0, result[:roof_w])
    assert_equal(0.0, result[:balcony_w])
    assert_equal(0.0, result[:combined_w])
    assert_equal(0.0, result[:balcony_kwh])
  end
end

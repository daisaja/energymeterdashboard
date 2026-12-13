require_relative 'test_helper'
require_relative '../jobs/solar_watts'
require 'ostruct'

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

  # Erster Abruf fehlgeschlagen: kein Tageswert (nil) statt einer falschen 0
  def test_balcony_kwh_stays_nil_until_valid_reading
    $balcony_kwh_current_day = nil
    update_balcony_kwh(OpenStruct.new(reachable: false, yield_day: 0.0))
    assert_nil($balcony_kwh_current_day)

    update_balcony_kwh(OpenStruct.new(reachable: true, yield_day: 1440.0))
    assert_equal(1.44, $balcony_kwh_current_day)

    # Danach nicht erreichbar: letzter gültiger Wert bleibt
    update_balcony_kwh(OpenStruct.new(reachable: false, yield_day: 0.0))
    assert_equal(1.44, $balcony_kwh_current_day)
  ensure
    $balcony_kwh_current_day = nil
  end
end

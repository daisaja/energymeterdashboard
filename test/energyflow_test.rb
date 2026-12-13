require_relative 'test_helper'
require 'ostruct'
require_relative '../jobs/energyflow'

class EnergyflowTest < Minitest::Test
  def test_house_consumption_solar_only
    # Solar produces 2400W, nothing else active
    payload = build_energyflow_payload(
      OpenStruct.new(grid_supply_current: 0.0, grid_feed_current: 0.0),
      OpenStruct.new(solar_watts_current: 2400),
      OpenStruct.new(power_watts: 0.0, soc_percent: 80),
      OpenStruct.new(heating_watts_current: 0)
    )
    assert_equal 2400, payload[:house_w]
    assert_equal 2400, payload[:solar_w]
    assert_equal 0,    payload[:grid_w]
  end

  def test_house_consumption_grid_supply
    # 1kW from grid, 0 solar
    payload = build_energyflow_payload(
      OpenStruct.new(grid_supply_current: 1.0, grid_feed_current: 0.0),
      OpenStruct.new(solar_watts_current: 0),
      OpenStruct.new(power_watts: 0.0, soc_percent: 50),
      OpenStruct.new(heating_watts_current: 0)
    )
    assert_equal 1000, payload[:house_w]
    assert_equal 1000, payload[:grid_w]   # positive = supply (Bezug)
  end

  def test_grid_w_negative_when_feeding_in
    # Solar produces 3kW, house uses 1kW → feed 2kW
    payload = build_energyflow_payload(
      OpenStruct.new(grid_supply_current: 0.0, grid_feed_current: 2.0),
      OpenStruct.new(solar_watts_current: 3000),
      OpenStruct.new(power_watts: 0.0, soc_percent: 100),
      OpenStruct.new(heating_watts_current: 0)
    )
    assert_equal(-2000, payload[:grid_w])   # negative = Einspeisung
    assert_equal 1000,  payload[:house_w]   # 3000 - 2000 = 1000W house
  end

  def test_battery_discharge_adds_to_house
    # Battery discharges 500W (power_watts = -500)
    payload = build_energyflow_payload(
      OpenStruct.new(grid_supply_current: 0.0, grid_feed_current: 0.0),
      OpenStruct.new(solar_watts_current: 1000),
      OpenStruct.new(power_watts: -500.0, soc_percent: 60),
      OpenStruct.new(heating_watts_current: 0)
    )
    assert_equal(-500, payload[:battery_w])
    assert_equal 1500, payload[:house_w]    # 1000 solar + 500 discharge
  end

  def test_battery_charging_is_not_house_consumption
    # Batterie lädt 800W: Der Strom geht in den Speicher, nicht in den Hausverbrauch
    payload = build_energyflow_payload(
      OpenStruct.new(grid_supply_current: 0.0, grid_feed_current: 0.0),
      OpenStruct.new(solar_watts_current: 3000),
      OpenStruct.new(power_watts: 800.0, soc_percent: 40),
      OpenStruct.new(heating_watts_current: 0)
    )
    assert_equal 800,  payload[:battery_w]
    assert_equal 2200, payload[:house_w]   # 3000 Solar - 800 Laden
  end

  def test_heatpump_w_from_heating_client
    payload = build_energyflow_payload(
      OpenStruct.new(grid_supply_current: 0.5, grid_feed_current: 0.0),
      OpenStruct.new(solar_watts_current: 0),
      OpenStruct.new(power_watts: 0.0, soc_percent: 70),
      OpenStruct.new(heating_watts_current: 600)
    )
    assert_equal 600, payload[:heatpump_w]
  end

  def test_battery_soc_included
    payload = build_energyflow_payload(
      OpenStruct.new(grid_supply_current: 0.0, grid_feed_current: 0.0),
      OpenStruct.new(solar_watts_current: 0),
      OpenStruct.new(power_watts: 0.0, soc_percent: 78),
      OpenStruct.new(heating_watts_current: 0)
    )
    assert_equal 78, payload[:battery_soc]
  end

  def test_kwh_or_nil_keeps_unknown_value_nil
    assert_nil kwh_or_nil(nil)
    assert_equal 0.0, kwh_or_nil(0)
    assert_equal 3.4, kwh_or_nil('3.4')
  end

  # --- Quellen-Anteile des Hauses ---

  def test_shares_solar_only
    assert_equal({ solar: 100, grid: 0, battery: 0 }, house_source_shares(2400, 0, 0, 0))
  end

  def test_shares_mixed
    assert_equal({ solar: 50, grid: 25, battery: 25 }, house_source_shares(1000, 500, 0, -500))
  end

  def test_shares_night_all_zero
    assert_equal({ solar: 0, grid: 0, battery: 0 }, house_source_shares(0, 0, 0, 0))
  end

  def test_shares_noise_clamped
    # Solar 100 W, Einspeisung 80 W, Laden 50 W -> Solar ins Haus negativ, wird auf 0 begrenzt
    assert_equal({ solar: 0, grid: 100, battery: 0 }, house_source_shares(100, 300, 80, 50))
  end

  def test_shares_sum_to_100
    shares = house_source_shares(333, 333, 0, -334)
    assert_equal 100, shares.values.sum
  end

  # --- Payload: Dach/Balkon, Richtungen, Wallbox ---

  def payload_for(grid: [0.0, 0.0], solar: {}, battery: 0.0, wallbox: nil)
    build_energyflow_payload(
      OpenStruct.new(grid_supply_current: grid[0], grid_feed_current: grid[1]),
      OpenStruct.new({ solar_watts_current: 0 }.merge(solar)),
      OpenStruct.new(power_watts: battery, soc_percent: 50),
      OpenStruct.new(heating_watts_current: 0),
      wallbox
    )
  end

  def test_payload_roof_and_balcony
    payload = payload_for(solar: { solar_watts_current: 2200, roof_watts: 1800, balcony_watts: 400 })
    assert_equal 1800, payload[:roof_w]
    assert_equal 400,  payload[:balcony_w]
    assert_equal 2200, payload[:solar_w]
  end

  def test_payload_roof_defaults_to_total_without_split
    payload = payload_for(solar: { solar_watts_current: 2200 })
    assert_equal 2200, payload[:roof_w]
    assert_equal 0,    payload[:balcony_w]
  end

  def test_payload_clamps_negative_solar
    payload = payload_for(solar: { solar_watts_current: 400, roof_watts: -1, balcony_watts: 400 })
    assert_equal 0,   payload[:roof_w]
    assert_equal 400, payload[:balcony_w]
  end

  def test_payload_grid_and_battery_directions
    payload = payload_for(grid: [1.0, 0.0], battery: 300.0)
    assert_equal 1000, payload[:grid_supply_w]
    assert_equal 0,    payload[:grid_feed_w]
    assert_equal 300,  payload[:battery_charge_w]
    assert_equal 0,    payload[:battery_discharge_w]
  end

  def test_payload_car
    wallbox = OpenStruct.new(watts: 11040, kwh_today: 5.7, vehicle_connected: true, reachable: true)
    payload = payload_for(wallbox: wallbox)
    assert_equal 11040, payload[:car_w]
    assert_equal 5.7,   payload[:car_kwh]
    assert_equal true,  payload[:car_connected]
    assert_equal true,  payload[:car_reachable]

    payload = payload_for(wallbox: nil)
    assert_nil payload[:car_w]
    assert_nil payload[:car_kwh]
    assert_equal false, payload[:car_reachable]
  end

  def test_payload_house_unchanged_by_car
    wallbox = OpenStruct.new(watts: 11040, kwh_today: 5.7, vehicle_connected: true, reachable: true)
    args = { grid: [2.0, 0.0], solar: { solar_watts_current: 1000 }, battery: -200.0 }
    assert_equal payload_for(**args)[:house_w], payload_for(**args, wallbox: wallbox)[:house_w]
  end

  def test_payload_contains_shares
    payload = payload_for(solar: { solar_watts_current: 1000 }, grid: [0.5, 0.0], battery: -500.0)
    assert_equal 50, payload[:share_solar]
    assert_equal 25, payload[:share_grid]
    assert_equal 25, payload[:share_battery]
  end

  def test_house_kwh_today_sums_counters
    # Bezug 10 + Dach 3 + Balkon 0,5 - Einspeisung 1 + Entladen 2 - Laden 1,5
    assert_equal 13.0, house_kwh_today(10.0, 3.0, 0.5, 1.0, 2.0, 1.5)
  end

  def test_house_kwh_today_nil_when_any_input_missing
    assert_nil house_kwh_today(10.0, 3.0, 0.5, 1.0, nil, 1.5)
    assert_nil house_kwh_today(nil, 3.0, 0.5, 1.0, 2.0, 1.5)
  end

  def test_house_kwh_today_never_negative
    assert_equal 0.0, house_kwh_today(0.0, 1.0, 0.0, 5.0, 0.0, 0.0)
  end

  DAILY_GLOBALS = %i[$kwh_supply_current_day $solar_kwh_current_day $balcony_kwh_current_day
                     $kwh_feed_current_day $battery_out_kwh_current_day $battery_in_kwh_current_day
                     $day_state_initialized $day_period_key $wallbox_kwh_current_day].freeze
  NOW = Time.new(2026, 12, 13, 14, 0)
  TODAY_VALUES = {
    '$kwh_supply_current_day' => 10.0, '$solar_kwh_current_day' => 3.0, '$balcony_kwh_current_day' => 0.5,
    '$kwh_feed_current_day' => 1.0, '$battery_out_kwh_current_day' => 2.0, '$battery_in_kwh_current_day' => 1.5,
    '$day_state_initialized' => true, '$day_period_key' => '2026-12-13'
  }.freeze

  # Setzt die Tages-Globals (alle von heute) plus Abweichungen und stellt danach alles zurück.
  def with_daily_globals(overrides = {})
    saved = DAILY_GLOBALS.to_h { |g| [g, eval(g.to_s)] }
    reset_day_counters
    $day_counters_loaded = true
    %i[wallbox bat_out bat_in].each { |name| $day_counters[name] = { key: '2026-12-13', baseline: 1.0 } }
    TODAY_VALUES.merge(overrides).each { |g, value| eval("#{g} = #{value.inspect}") }
    yield
  ensure
    saved.each { |g, value| eval("#{g} = #{value.inspect}") }
    reset_day_counters
  end

  def test_daily_kwh_payload_contains_house_kwh
    with_daily_globals do
      daily = energyflow_daily_kwh(NOW)
      assert_equal 13.0, daily[:house_kwh]
      assert_equal 3.0,  daily[:solar_kwh]
      assert_equal 10.0, daily[:grid_kwh]
      assert_equal 0.5,  daily[:balcony_kwh]
    end
    with_daily_globals('$battery_in_kwh_current_day' => nil) do
      assert_nil energyflow_daily_kwh(NOW)[:house_kwh]
    end
  end

  def test_daily_kwh_house_nil_while_grid_day_job_not_initialized
    overrides = { '$kwh_supply_current_day' => 0.0, '$kwh_feed_current_day' => 0.0 }
    with_daily_globals(overrides.merge('$day_state_initialized' => false)) do
      daily = energyflow_daily_kwh(NOW)
      assert_nil daily[:house_kwh]
      assert_nil daily[:grid_kwh]
    end
    with_daily_globals(overrides) do
      assert_equal 4.0, energyflow_daily_kwh(NOW)[:house_kwh]
    end
  end

  # vzlogger über Mitternacht offline: Bezug/Einspeisung sind noch die Werte von gestern
  def test_daily_kwh_ignores_grid_values_from_yesterday
    with_daily_globals('$day_period_key' => '2026-12-12') do
      daily = energyflow_daily_kwh(NOW)
      assert_nil daily[:house_kwh]
      assert_nil daily[:grid_kwh]
    end
  end

  # Powerwall über Mitternacht offline: Entladen/Laden sind noch die Werte von gestern
  def test_daily_kwh_ignores_battery_values_from_yesterday
    with_daily_globals do
      $day_counters[:bat_out][:key] = '2026-12-12'
      assert_nil energyflow_daily_kwh(NOW)[:house_kwh]
    end
    with_daily_globals do
      $day_counters[:bat_in][:key] = nil
      assert_nil energyflow_daily_kwh(NOW)[:house_kwh]
    end
  end

  # OpenDTU bzw. SMA noch ohne gültigen Wert: "– kWh" statt einer falschen 0
  def test_daily_kwh_keeps_missing_solar_values_nil
    with_daily_globals('$balcony_kwh_current_day' => nil) do
      daily = energyflow_daily_kwh(NOW)
      assert_nil daily[:balcony_kwh]
      assert_nil daily[:house_kwh]
    end
    with_daily_globals('$solar_kwh_current_day' => nil) do
      daily = energyflow_daily_kwh(NOW)
      assert_nil daily[:solar_kwh]
      assert_nil daily[:house_kwh]
    end
  end

  def test_energyflow_wallbox_uses_only_todays_kwh
    with_daily_globals('$wallbox_kwh_current_day' => 7.5) do
      $wallbox_reachable = true
      assert_equal 7.5, energyflow_wallbox(NOW).kwh_today

      $day_counters[:wallbox][:key] = '2026-12-12'
      wallbox = energyflow_wallbox(NOW)
      assert_nil wallbox.kwh_today
      assert_equal true, wallbox.reachable

      $wallbox_reachable = false
      assert_nil energyflow_wallbox(NOW)
    end
  ensure
    $wallbox_reachable = false
  end
end

require_relative 'test_helper'
require_relative '../jobs/grid_consumption_per_day'
require_relative '../jobs/grid_consumption_per_month'
require_relative '../jobs/powerwall'
require 'fileutils'
require 'tmpdir'
require 'ostruct'

class PowerwallJobTest < Minitest::Test
  DAY = Time.new(2026, 12, 13, 14, 0)

  def setup
    @tmp_dir = Dir.mktmpdir
    ENV['STATE_FILE'] = File.join(@tmp_dir, 'state.json')
    $day_state_initialized   = true
    $month_state_initialized = true
    $day_period_key = '2026-12-13'
    reset_day_counters
    $battery_out_kwh_current_day = nil
    $battery_in_kwh_current_day  = nil
  end

  def teardown
    ENV.delete('STATE_FILE')
    FileUtils.remove_entry(@tmp_dir)
  end

  def client(reachable:, out:, inn:)
    OpenStruct.new(reachable: reachable, power_watts: -500.0, soc_percent: 80.0,
                   battery_exported_kwh: out, battery_imported_kwh: inn)
  end

  def test_sets_live_values_and_day_counters
    update_powerwall_globals(client(reachable: true, out: 11903.509, inn: 13640.678), DAY)
    assert_equal(-500.0, $powerwall_battery_power)
    assert_equal(80.0, $powerwall_soc_percent)
    assert_equal(0.0, $battery_out_kwh_current_day)
    assert_equal(0.0, $battery_in_kwh_current_day)

    update_powerwall_globals(client(reachable: true, out: 11906.0, inn: 13641.0), Time.new(2026, 12, 13, 18, 0))
    assert_equal(2.5, $battery_out_kwh_current_day)
    assert_equal(0.3, $battery_in_kwh_current_day)
  end

  def test_stale_values_while_unreachable_do_not_set_midnight_baseline
    update_powerwall_globals(client(reachable: true, out: 11903.509, inn: 13640.678), DAY)
    $battery_out_kwh_current_day = 4.2

    # Nach Mitternacht nicht erreichbar, Client liefert noch die alten Stände
    update_powerwall_globals(client(reachable: false, out: 11903.509, inn: 13640.678),
                             Time.new(2026, 12, 14, 0, 0, 5))
    assert_equal('2026-12-13', $day_counters[:bat_out][:key])
    assert_equal(4.2, $battery_out_kwh_current_day)

    update_powerwall_globals(client(reachable: true, out: 11910.0, inn: 13645.0), Time.new(2026, 12, 14, 6, 0))
    assert_equal('2026-12-14', $day_counters[:bat_out][:key])
    assert_equal(11910.0, $day_counters[:bat_out][:baseline])
    assert_equal(0.0, $battery_out_kwh_current_day)
  end
end

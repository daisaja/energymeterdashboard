require_relative 'test_helper'
require_relative '../jobs/grid_consumption_per_day'
require_relative '../jobs/grid_consumption_per_month'
require_relative '../jobs/wall_connector'
require 'fileutils'
require 'tmpdir'
require 'ostruct'

class WallConnectorJobTest < Minitest::Test
  DAY = Time.new(2026, 12, 13, 14, 0)

  def setup
    @tmp_dir = Dir.mktmpdir
    ENV['STATE_FILE'] = File.join(@tmp_dir, 'state.json')
    $day_state_initialized   = true
    $month_state_initialized = true
    $day_period_key               = '2026-12-13'
    $meter_count_supply_yesterday = 1000.0
    $meter_count_feed_yesterday   = 500.0
    reset_day_counters
  end

  def teardown
    ENV.delete('STATE_FILE')
    FileUtils.remove_entry(@tmp_dir)
  end

  def write_state(day_extra)
    day = { 'date' => '2026-12-13', 'supply_baseline' => 1000.0, 'feed_baseline' => 500.0,
            'last_supply' => 0.0, 'last_feed' => 0.0 }.merge(day_extra)
    StateManager.save(day: day, month: { 'date' => '2026-12' }, year: { 'date' => '2026' })
  end

  def test_stale_lifetime_while_unreachable_does_not_set_midnight_baseline
    online  = OpenStruct.new(reachable: true, lifetime_kwh: 4224.262, power_watts: 0.0, vehicle_connected: false)
    offline = OpenStruct.new(reachable: false, lifetime_kwh: 4224.262, power_watts: 0.0, vehicle_connected: false)
    update_wallbox_globals(online, DAY)
    $wallbox_kwh_current_day = 7.5

    # Nach Mitternacht offline, Client liefert noch den alten Stand: keine neue Basis
    update_wallbox_globals(offline, Time.new(2026, 12, 14, 0, 0, 5))
    assert_equal('2026-12-13', $day_counters[:wallbox][:key])
    assert_equal(4224.262, $day_counters[:wallbox][:baseline])
    assert_equal(7.5, $wallbox_kwh_current_day)

    # Erster erreichbarer Abruf holt die Basis nach
    back = OpenStruct.new(reachable: true, lifetime_kwh: 4240.0, power_watts: 0.0, vehicle_connected: false)
    update_wallbox_globals(back, Time.new(2026, 12, 14, 6, 0))
    assert_equal('2026-12-14', $day_counters[:wallbox][:key])
    assert_equal(4240.0, $day_counters[:wallbox][:baseline])
    assert_equal(0.0, $wallbox_kwh_current_day)
  end

  def test_first_call_sets_baseline_and_returns_zero
    assert_equal(0.0, wallbox_kwh_today(4224.262, DAY))
    assert_equal('2026-12-13', $day_counters[:wallbox][:key])
    assert_equal(4224.262, $day_counters[:wallbox][:baseline])
  end

  def test_accumulates_during_day
    wallbox_kwh_today(4224.262, DAY)
    assert_equal(5.7, wallbox_kwh_today(4230.0, Time.new(2026, 12, 13, 14, 30)))
  end

  def test_rollover_at_midnight
    wallbox_kwh_today(4224.262, DAY)
    assert_equal(0.0, wallbox_kwh_today(4240.0, Time.new(2026, 12, 14, 0, 0, 5)))
    assert_equal('2026-12-14', $day_counters[:wallbox][:key])
    assert_equal(4240.0, $day_counters[:wallbox][:baseline])
  end

  def test_restores_baseline_from_state
    write_state('wallbox_date' => '2026-12-13', 'wallbox_baseline' => 4200.0)
    assert_equal(24.3, wallbox_kwh_today(4224.262, DAY))
    assert_equal(4200.0, $day_counters[:wallbox][:baseline])
  end

  def test_ignores_stale_or_invalid_state
    write_state('wallbox_date' => '2026-12-12', 'wallbox_baseline' => 4200.0)
    assert_equal(0.0, wallbox_kwh_today(4224.262, DAY))
    assert_equal(4224.262, $day_counters[:wallbox][:baseline])

    reset_day_counters
    write_state('wallbox_date' => '2026-12-13', 'wallbox_baseline' => 0)
    assert_equal(0.0, wallbox_kwh_today(4224.262, DAY))
    assert_equal(4224.262, $day_counters[:wallbox][:baseline])
  end

  def test_old_state_without_wallbox_keys
    write_state({})
    assert_equal(0.0, wallbox_kwh_today(4224.262, DAY))
    assert_equal(4224.262, $day_counters[:wallbox][:baseline])
  end

  def test_nil_or_zero_reading_never_becomes_baseline
    assert_nil(wallbox_kwh_today(nil, DAY))
    assert_nil(wallbox_kwh_today(0.0, DAY))
    assert_nil($day_counters[:wallbox][:baseline])
  end

  def test_nil_reading_returns_nil_even_with_baseline
    wallbox_kwh_today(4224.262, DAY)
    assert_nil(wallbox_kwh_today(nil, DAY))
    assert_nil(wallbox_kwh_today(0.0, DAY))
    assert_equal(4224.262, $day_counters[:wallbox][:baseline])
  end

  def test_catch_up_after_offline_at_midnight
    wallbox_kwh_today(4224.262, DAY)
    assert_nil(wallbox_kwh_today(nil, Time.new(2026, 12, 14, 0, 0, 5)))
    assert_equal('2026-12-13', $day_counters[:wallbox][:key])
    assert_equal(0.0, wallbox_kwh_today(4250.0, Time.new(2026, 12, 14, 7, 0)))
    assert_equal('2026-12-14', $day_counters[:wallbox][:key])
    assert_equal(4250.0, $day_counters[:wallbox][:baseline])
  end

  def test_never_negative
    $day_counters_loaded = true
    $day_counters[:wallbox][:key] = '2026-12-13'
    $day_counters[:wallbox][:baseline] = 4300.0
    assert_equal(0.0, wallbox_kwh_today(4299.0, DAY))
  end

  def test_day_job_save_keeps_wallbox_keys
    $day_counters[:wallbox][:key] = '2026-12-13'
    $day_counters[:wallbox][:baseline] = 4224.262
    save_all_state(DAY)
    day = StateManager.load['day']
    assert_equal(4224.262, day['wallbox_baseline'])
    assert_equal('2026-12-13', day['wallbox_date'])
  end

  def test_rollover_persists_baseline
    wallbox_kwh_today(4224.262, DAY)
    assert_equal(4224.262, StateManager.load['day']['wallbox_baseline'])
  end

  def test_early_save_does_not_wipe_persisted_baseline
    write_state('wallbox_date' => '2026-12-13', 'wallbox_baseline' => 4200.0)
    save_all_state(DAY)
    assert_equal(4200.0, StateManager.load['day']['wallbox_baseline'])
    assert_equal(24.3, wallbox_kwh_today(4224.262, DAY))
    assert_equal(4200.0, StateManager.load['day']['wallbox_baseline'])
  end
end

require_relative 'test_helper'
require_relative '../jobs/grid_consumption_per_day'
require_relative '../jobs/grid_consumption_per_month'
require_relative '../jobs/meter_helper/day_counter_state'
require 'fileutils'
require 'tmpdir'

# Gemeinsamer Tageszähler-Baustein (Wallbox, Batterie Entladen/Laden).
class DayCounterStateTest < Minitest::Test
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

  def counter(name)
    $day_counters[name]
  end

  def test_first_call_sets_baseline_and_returns_zero
    assert_equal(0.0, day_counter_kwh(:bat_out, 11903.509, DAY))
    assert_equal('2026-12-13', counter(:bat_out)[:key])
    assert_equal(11903.509, counter(:bat_out)[:baseline])
  end

  def test_accumulates_during_day
    day_counter_kwh(:bat_out, 11903.509, DAY)
    assert_equal(2.5, day_counter_kwh(:bat_out, 11906.0, Time.new(2026, 12, 13, 18, 0)))
  end

  def test_counters_are_independent
    day_counter_kwh(:bat_out, 11903.509, DAY)
    day_counter_kwh(:bat_in, 13640.678, DAY)
    assert_equal(1.3, day_counter_kwh(:bat_in, 13642.0, Time.new(2026, 12, 13, 15, 0)))
    assert_equal(11903.509, counter(:bat_out)[:baseline])
    assert_equal(13640.678, counter(:bat_in)[:baseline])
    assert_nil(counter(:wallbox)[:baseline])
  end

  def test_rollover_at_midnight
    day_counter_kwh(:bat_out, 11903.509, DAY)
    assert_equal(0.0, day_counter_kwh(:bat_out, 11910.0, Time.new(2026, 12, 14, 0, 0, 5)))
    assert_equal('2026-12-14', counter(:bat_out)[:key])
    assert_equal(11910.0, counter(:bat_out)[:baseline])
  end

  def test_restores_baseline_from_state
    write_state('bat_out_date' => '2026-12-13', 'bat_out_baseline' => 11900.0,
                'bat_in_date' => '2026-12-13', 'bat_in_baseline' => 13640.0)
    assert_equal(3.5, day_counter_kwh(:bat_out, 11903.509, DAY))
    assert_equal(0.7, day_counter_kwh(:bat_in, 13640.678, DAY))
  end

  def test_ignores_stale_or_invalid_state
    write_state('bat_out_date' => '2026-12-12', 'bat_out_baseline' => 11900.0)
    assert_equal(0.0, day_counter_kwh(:bat_out, 11903.509, DAY))
    assert_equal(11903.509, counter(:bat_out)[:baseline])

    reset_day_counters
    write_state('bat_out_date' => '2026-12-13', 'bat_out_baseline' => 0)
    assert_equal(0.0, day_counter_kwh(:bat_out, 11903.509, DAY))
    assert_equal(11903.509, counter(:bat_out)[:baseline])
  end

  def test_old_state_without_keys
    write_state({})
    assert_equal(0.0, day_counter_kwh(:bat_out, 11903.509, DAY))
    assert_equal(11903.509, counter(:bat_out)[:baseline])
  end

  def test_nil_or_zero_reading_never_becomes_baseline
    assert_nil(day_counter_kwh(:bat_out, nil, DAY))
    assert_nil(day_counter_kwh(:bat_out, 0.0, DAY))
    assert_nil(counter(:bat_out)[:baseline])
  end

  def test_catch_up_after_outage_at_midnight
    day_counter_kwh(:bat_out, 11903.509, DAY)
    assert_nil(day_counter_kwh(:bat_out, nil, Time.new(2026, 12, 14, 0, 0, 5)))
    assert_equal('2026-12-13', counter(:bat_out)[:key])
    assert_equal(0.0, day_counter_kwh(:bat_out, 11912.0, Time.new(2026, 12, 14, 7, 0)))
    assert_equal('2026-12-14', counter(:bat_out)[:key])
    assert_equal(11912.0, counter(:bat_out)[:baseline])
  end

  def test_never_negative
    $day_counters_loaded = true
    counter(:bat_out)[:key] = '2026-12-13'
    counter(:bat_out)[:baseline] = 11910.0
    assert_equal(0.0, day_counter_kwh(:bat_out, 11903.509, DAY))
  end

  def test_new_baseline_is_persisted
    day_counter_kwh(:bat_out, 11903.509, DAY)
    day_counter_kwh(:bat_in, 13640.678, DAY)
    day = StateManager.load['day']
    assert_equal('2026-12-13', day['bat_out_date'])
    assert_equal(11903.509, day['bat_out_baseline'])
    assert_equal('2026-12-13', day['bat_in_date'])
    assert_equal(13640.678, day['bat_in_baseline'])
  end

  def test_early_save_does_not_wipe_persisted_baselines
    write_state('bat_out_date' => '2026-12-13', 'bat_out_baseline' => 11900.0,
                'bat_in_date' => '2026-12-13', 'bat_in_baseline' => 13640.0,
                'wallbox_date' => '2026-12-13', 'wallbox_baseline' => 4200.0)
    save_all_state(DAY)
    day = StateManager.load['day']
    assert_equal(11900.0, day['bat_out_baseline'])
    assert_equal(13640.0, day['bat_in_baseline'])
    assert_equal(4200.0, day['wallbox_baseline'])
    assert_equal(3.5, day_counter_kwh(:bat_out, 11903.509, DAY))
  end

  def test_snapshot_right_after_load_contains_persisted_baselines
    write_state('bat_out_date' => '2026-12-13', 'bat_out_baseline' => 11900.0,
                'bat_in_date' => '2026-12-13', 'bat_in_baseline' => 13640.0,
                'wallbox_date' => '2026-12-13', 'wallbox_baseline' => 4200.0)
    state = day_counter_state(DAY)
    assert_equal(11900.0, state['bat_out_baseline'])
    assert_equal(13640.0, state['bat_in_baseline'])
    assert_equal(4200.0, state['wallbox_baseline'])
    assert_equal('2026-12-13', state['wallbox_date'])
  end

  # Scheduler-Threads: Solange ein Thread lädt, darf ein anderer weder ungeladene Zähler
  # sehen noch ein zweites Mal laden.
  def test_concurrent_access_waits_for_load_and_loads_once
    write_state('bat_out_date' => '2026-12-13', 'bat_out_baseline' => 11900.0,
                'bat_in_date' => '2026-12-13', 'bat_in_baseline' => 13640.0)
    original = StateManager.method(:load)
    loads = 0
    StateManager.define_singleton_method(:load) do
      loads += 1
      sleep 0.05
      original.call
    end
    snapshots = Array.new(4) { Thread.new { day_counter_state(DAY) } }.map(&:value)
    kwh = Thread.new { day_counter_kwh(:bat_out, 11903.509, DAY) }.value

    assert_equal(1, loads)
    snapshots.each { |s| assert_equal(11900.0, s['bat_out_baseline']) }
    assert_equal(3.5, kwh)
  ensure
    StateManager.define_singleton_method(:load, original) if original
  end

  def test_current_key_accessor
    assert_nil(day_counter_key(:bat_out, DAY))
    day_counter_kwh(:bat_out, 11903.509, DAY)
    assert_equal('2026-12-13', day_counter_key(:bat_out, DAY))
  end

  def test_day_counter_state_keys
    day_counter_kwh(:bat_in, 13640.678, DAY)
    state = day_counter_state(DAY)
    assert_equal(%w[wallbox_date wallbox_baseline bat_out_date bat_out_baseline bat_in_date bat_in_baseline].sort,
                 state.keys.sort)
    assert_equal(13640.678, state['bat_in_baseline'])
    assert_nil(state['bat_out_baseline'])
  end
end

require 'fileutils'
require 'tmpdir'
require_relative '../../jobs/grid_consumption_per_day'
require_relative '../../jobs/grid_consumption_per_month'
require_relative '../../jobs/meter_helper/day_counter_state'

# Gemeinsames Setup für Tests der Tageszähler (Wallbox, Powerwall): eigene state.json im
# Temp-Verzeichnis, Tag und Monat initialisiert, Tageszähler zurückgesetzt.
module DayCounterTestHelper
  def setup
    @tmp_dir = Dir.mktmpdir
    ENV['STATE_FILE'] = File.join(@tmp_dir, 'state.json')
    $day_state_initialized        = true
    $month_state_initialized      = true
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
end

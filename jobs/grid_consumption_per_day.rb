require_relative 'meter_helper/grid_meter_client'
require_relative 'meter_helper/state_manager'
require_relative 'meter_helper/wallbox_day_state'

$kwh_supply_last_day          = 0.0
$kwh_supply_current_day       = 0.0
$meter_count_supply_yesterday = 0.0

$kwh_feed_last_day          = 0.0
$kwh_feed_current_day       = 0.0
$meter_count_feed_yesterday = 0.0

$day_state_initialized = false
$day_period_key         = nil

if defined?(SCHEDULER)
  SCHEDULER.every '5s', :first_in => 0 do |job|
    grid_measurements = GridMeasurements.new()

    unless $day_state_initialized
      $day_state_initialized = load_day_state(grid_measurements.grid_supply_total, grid_measurements.grid_feed_total)
    end

    # Ohne gueltige Baseline (Zaehler nicht erreichbar) diesen Durchlauf auslassen
    next unless $day_state_initialized

    calculate_deltas(grid_measurements.grid_supply_total, grid_measurements.grid_feed_total)

    send_event('meter_grid_supply_sum', { current: $kwh_supply_current_day, last: $kwh_supply_last_day })
    send_event('meter_grid_feed_sum',   { current: $kwh_feed_current_day,   last: $kwh_feed_last_day })
  end
end

# Load persisted baselines on startup. If the saved state is from today, restore it
# so current-day consumption continues correctly after a restart. Otherwise fall back
# to using the current meter reading as the new baseline (degraded mode: today's
# consumption will be counted from the restart moment, not from midnight).
# Gibt true zurueck, wenn eine gueltige Baseline gesetzt wurde. Ein Zaehlerstand <= 0
# (Fehlerwert des Meter-Clients) wird nie als Baseline uebernommen (-> false, Retry).
def load_day_state(current_supply, current_feed, now = Time.now)
  state = StateManager.load
  if state && state['day']['date'] == now.strftime('%Y-%m-%d') &&
     state['day']['supply_baseline'].to_f > 0 && state['day']['feed_baseline'].to_f > 0
    puts "[DayJob] Restoring day state from #{state['saved_at']}"
    $day_period_key               = state['day']['date']
    $meter_count_supply_yesterday = state['day']['supply_baseline']
    $meter_count_feed_yesterday   = state['day']['feed_baseline']
    $kwh_supply_last_day          = state['day']['last_supply'].to_f
    $kwh_feed_last_day            = state['day']['last_feed'].to_f
  else
    unless current_supply.to_f > 0 && current_feed.to_f > 0
      puts "[DayJob] No valid day state and invalid meter reading — retrying"
      return false
    end
    puts "[DayJob] No valid day state — using current reading as baseline"
    $day_period_key               = now.strftime('%Y-%m-%d')
    $meter_count_supply_yesterday = current_supply
    $meter_count_feed_yesterday   = current_feed
  end
  # Fallback-Baseline sofort persistieren (ersetzt ggf. 0-Baselines in state.json);
  # save_all_state schreibt erst, wenn auch der andere Job initialisiert ist.
  $day_state_initialized = true
  save_all_state(now)
  true
end

# Zählerstand um 00:00 Uhr:           580.7 (meter_count_feed_at_midnight)
# aktueller Zählerstand um 20:00 Uhr: 602.7 (meter_count_feed_now)
# delta:                               12.0 (kwh_feed_current_day)
# gestern:                              6.9 (kwh_feed_last_day)
# Tageswechsel genau einmal pro Tag (Vergleich des Perioden-Keys statt Zeitfenster).
def calculate_deltas(supply_now, feed_now, now = Time.now)
  # Ungueltiger Zaehlerstand: Werte unveraendert lassen (sonst negative Differenzen)
  return unless supply_now.to_f > 0 && feed_now.to_f > 0

  current_key = now.strftime('%Y-%m-%d')
  if rollover_due?($day_period_key, current_key, supply_now, feed_now)
    $kwh_supply_last_day          = $kwh_supply_current_day
    $kwh_feed_last_day            = $kwh_feed_current_day
    $meter_count_supply_yesterday = supply_now
    $meter_count_feed_yesterday   = feed_now
    $day_period_key               = current_key
    save_all_state(now)
  end
  $kwh_supply_current_day = (supply_now - $meter_count_supply_yesterday).round(1)
  $kwh_feed_current_day   = (feed_now   - $meter_count_feed_yesterday).round(1)
end

# Persistiert Tag, Monat und Jahr gemeinsam. Solange nicht beide Jobs ihre Baselines
# geladen haben, wuerden die Initialwerte (0.0) der anderen Periode auf Platte landen.
def save_all_state(now = Time.now)
  return false unless $day_state_initialized && $month_state_initialized
  StateManager.save(day: current_day_state(now), month: current_month_state(now), year: current_year_state(now))
  true
end

def current_day_state(now = Time.now)
  # Gespeicherten Wallbox-Startwert vor dem ersten Schreiben laden, sonst überschreibt
  # ein früher Speichervorgang ihn mit nil (der Wallbox-Job lädt sonst erst im ersten Tick).
  load_wallbox_state(now.strftime('%Y-%m-%d')) unless $wallbox_state_loaded
  {
    'date'             => $day_period_key || now.strftime('%Y-%m-%d'),
    'supply_baseline'  => $meter_count_supply_yesterday,
    'feed_baseline'    => $meter_count_feed_yesterday,
    'last_supply'      => $kwh_supply_last_day,
    'last_feed'        => $kwh_feed_last_day,
    'wallbox_date'     => $wallbox_day_key,
    'wallbox_baseline' => $wallbox_day_baseline
  }
end

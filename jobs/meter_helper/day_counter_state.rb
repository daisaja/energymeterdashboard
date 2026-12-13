require_relative 'state_manager'
require_relative 'grid_meter_client'

# Gemeinsamer Tageszähler für kumulierte Zählerstände (kWh): Wallbox-Lebenszeitzähler,
# Powerwall Entladen (:bat_out) und Laden (:bat_in). Je Zähler werden Tagesstartwert und
# Perioden-Key im Abschnitt 'day' von state.json als '<name>_date'/'<name>_baseline'
# gespeichert (für die Wallbox abwärtskompatibel 'wallbox_date'/'wallbox_baseline').
# Liegt hier, damit grid_consumption_per_day und die Geräte-Jobs unabhängig von der
# Ladereihenfolge denselben Zustand nutzen.
DAY_COUNTER_NAMES = %i[wallbox bat_out bat_in].freeze

def reset_day_counters
  $day_counters        = DAY_COUNTER_NAMES.to_h { |name| [name, { key: nil, baseline: nil }] }
  $day_counters_loaded = false
end

reset_day_counters

# Übernimmt gespeicherte Startwerte nur, wenn sie von heute und > 0 sind.
def load_day_counters(today)
  $day_counters_loaded = true
  day = (StateManager.load || {})['day'] || {}
  DAY_COUNTER_NAMES.each do |name|
    baseline = day["#{name}_baseline"]
    next unless day["#{name}_date"] == today && baseline.to_f > 0

    puts "[DayCounter] Startwert #{name} aus State übernommen (#{baseline} kWh)"
    $day_counters[name] = { key: today, baseline: baseline.to_f }
  end
end

# Tagesdelta eines Zählers seit 00:00 (Zählerstand minus Tagesstartwert, >= 0, 1 Stelle).
# Ein Zählerstand nil/<= 0 wird nie Startwert und liefert nil (Rollover-Regeln wie in den
# Netzzähler-Jobs). War das Gerät um Mitternacht nicht erreichbar, wird der Startwert
# beim ersten gültigen Zählerstand nachgeholt.
def day_counter_kwh(name, reading, now = Time.now)
  today = now.strftime('%Y-%m-%d')
  load_day_counters(today) unless $day_counters_loaded

  return nil unless reading.to_f > 0

  counter = $day_counters.fetch(name)
  if rollover_due?(counter[:key], today, reading) || counter[:baseline].nil?
    counter[:baseline] = reading
    counter[:key]      = today
    # save_all_state kommt aus grid_consumption_per_day (schreibt erst, wenn Tag und Monat
    # initialisiert sind; sonst nimmt der nächste reguläre Speichervorgang den Wert mit).
    save_all_state(now) if defined?(save_all_state)
  end

  [reading - counter[:baseline], 0].max.round(1)
end

# Keys für den Abschnitt 'day' von state.json. Lädt vorher den gespeicherten Zustand,
# sonst überschreibt ein früher Speichervorgang (Netz-Jobs vor dem ersten Geräte-Tick)
# die gespeicherten Startwerte mit nil.
def day_counter_state(now = Time.now)
  load_day_counters(now.strftime('%Y-%m-%d')) unless $day_counters_loaded
  DAY_COUNTER_NAMES.each_with_object({}) do |name, state|
    state["#{name}_date"]     = $day_counters[name][:key]
    state["#{name}_baseline"] = $day_counters[name][:baseline]
  end
end

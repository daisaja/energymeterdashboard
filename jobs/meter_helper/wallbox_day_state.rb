require_relative 'state_manager'

# Tagesstartwert des Lebenszeit-Zählers der Wallbox (kWh) samt Perioden-Key; wird im
# Abschnitt 'day' von state.json mitgespeichert (siehe current_day_state). Liegt hier,
# damit grid_consumption_per_day und wall_connector unabhängig von der Ladereihenfolge
# denselben Zustand und dieselbe Lade-Funktion nutzen.
$wallbox_day_key      = nil
$wallbox_day_baseline = nil
$wallbox_state_loaded = false

# Übernimmt den gespeicherten Startwert nur, wenn er von heute und > 0 ist.
def load_wallbox_state(today)
  $wallbox_state_loaded = true
  day = (StateManager.load || {})['day'] || {}
  if day['wallbox_date'] == today && day['wallbox_baseline'].to_f > 0
    puts "[WallboxJob] Startwert aus State übernommen (#{day['wallbox_baseline']} kWh)"
    $wallbox_day_key      = today
    $wallbox_day_baseline = day['wallbox_baseline'].to_f
  end
end

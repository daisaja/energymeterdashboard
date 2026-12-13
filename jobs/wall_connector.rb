require_relative 'meter_helper/wall_connector_client'
require_relative 'meter_helper/grid_meter_client'
require_relative 'meter_helper/state_manager'
require_relative 'meter_helper/wallbox_day_state'

$wallbox_watts             = 0.0
$wallbox_kwh_current_day   = nil
$wallbox_vehicle_connected = false
$wallbox_reachable         = false

if defined?(SCHEDULER)
  SCHEDULER.every '5s', :first_in => 0, :overlap => false do |job|
    update_wallbox_globals(WallConnectorClient.new)
  end
end

# Setzt die Wallbox-Globals aus einem Client. Ohne Verbindung liefert der Client noch den
# letzten Lebenszeit-Stand (restore_last_values); der darf nicht als Tagesbasis dienen,
# sonst nähme der Rollover um Mitternacht den veralteten Wert als neuen Startwert.
def update_wallbox_globals(client, now = Time.now)
  $wallbox_reachable         = client.reachable
  $wallbox_watts             = client.power_watts
  $wallbox_vehicle_connected = client.vehicle_connected

  # Nicht erreichbar: letzte Tagessumme behalten statt auf nil zu setzen.
  kwh_today = wallbox_kwh_today(client.reachable ? client.lifetime_kwh : nil, now)
  $wallbox_kwh_current_day = kwh_today unless kwh_today.nil? && !client.reachable
end

# Tagessumme der geladenen Energie seit 00:00 (Lebenszeit-Zähler minus Tagesstartwert).
# Ein Zählerstand nil/<= 0 wird nie Startwert und liefert nil (Rollover-Regeln wie in den
# Netzzähler-Jobs). Ist die Wallbox um Mitternacht offline, wird der Startwert beim ersten
# gültigen Abruf nachgeholt.
def wallbox_kwh_today(lifetime_kwh, now = Time.now)
  today = now.strftime('%Y-%m-%d')
  load_wallbox_state(today) unless $wallbox_state_loaded

  return nil unless lifetime_kwh.to_f > 0

  if rollover_due?($wallbox_day_key, today, lifetime_kwh) || $wallbox_day_baseline.nil?
    $wallbox_day_baseline = lifetime_kwh
    $wallbox_day_key      = today
    save_all_state(now)
  end

  [lifetime_kwh - $wallbox_day_baseline, 0].max.round(1)
end

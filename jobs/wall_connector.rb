require_relative 'meter_helper/wall_connector_client'
require_relative 'meter_helper/grid_meter_client'
require_relative 'meter_helper/state_manager'
require_relative 'meter_helper/day_counter_state'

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

# Tagessumme der geladenen Energie seit 00:00 (Lebenszeit-Zähler minus Tagesstartwert),
# Regeln siehe day_counter_kwh.
def wallbox_kwh_today(lifetime_kwh, now = Time.now)
  day_counter_kwh(:wallbox, lifetime_kwh, now)
end

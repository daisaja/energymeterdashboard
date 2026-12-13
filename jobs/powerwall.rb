require_relative 'meter_helper/powerwall_client'
require_relative 'meter_helper/day_counter_state'

$powerwall_battery_power     = 0.0
$battery_out_kwh_current_day = nil
$battery_in_kwh_current_day  = nil

if defined?(SCHEDULER)
  SCHEDULER.every '5s', :first_in => 0, :overlap => false do |job|
    client = PowerwallClient.new
    update_powerwall_globals(client)

    send_event('powerwall_soc',    { value: client.soc_percent })
    send_event('powerwall_power',  { current: client.power_watts })
    send_event('powerwall_stored', { current: client.stored_kwh })
  end
end

# Setzt die Powerwall-Globals aus einem Client. Die Tageswerte (Entladen/Laden seit 00:00)
# werden nur bei erreichbarer Powerwall aktualisiert: Ohne Verbindung liefert der Client
# die letzten Zählerstände, die um Mitternacht nicht als Startwert dienen dürfen.
def update_powerwall_globals(client, now = Time.now)
  $powerwall_battery_power = client.power_watts
  $powerwall_soc_percent   = client.soc_percent
  return unless client.reachable

  $battery_out_kwh_current_day = day_counter_kwh(:bat_out, client.battery_exported_kwh, now)
  $battery_in_kwh_current_day  = day_counter_kwh(:bat_in,  client.battery_imported_kwh, now)
end

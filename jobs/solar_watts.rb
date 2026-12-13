require_relative 'meter_helper/grid_meter_client'
require_relative 'meter_helper/solar_meter_client'
require_relative 'meter_helper/opendtu_meter_client'

$solar_peak_of_the_day = 0

# Globale Werte fuer Dach (SMA), Balkon (OpenDTU) und Summe; werden vom Scheduler gesetzt
$solar_watts_roof          = 0.0
$solar_watts_balcony       = 0.0
# nil bis zum ersten gültigen OpenDTU-Abruf (Widget zeigt dann "– kWh" statt einer falschen 0)
$balcony_kwh_current_day   = nil

# Trennt Dach- und Balkonleistung und liefert die Summe sowie den Balkon-Tagesertrag in kWh.
# balcony_yield_day_wh kommt von OpenDTU in Wh (ganzzahlig gerundet).
def solar_split(roof_watts, balcony_watts, balcony_yield_day_wh)
  roof_w    = roof_watts.to_f
  balcony_w = balcony_watts.to_f
  {
    roof_w: roof_w,
    balcony_w: balcony_w,
    combined_w: roof_w + balcony_w,
    balcony_kwh: balcony_wh_to_kwh(balcony_yield_day_wh)
  }
end

def balcony_wh_to_kwh(yield_day_wh)
  (yield_day_wh.to_f / 1000.0).round(2)
end

# Balkon-Tagesertrag nur aus einem erfolgreichen OpenDTU-Abruf übernehmen; sonst bleibt
# der letzte gültige Wert (bzw. nil) stehen.
def update_balcony_kwh(opendtu)
  $balcony_kwh_current_day = balcony_wh_to_kwh(opendtu.yield_day) if opendtu.reachable
end

if defined?(SCHEDULER)
  SCHEDULER.every '2s', :first_in => 0, :overlap => false do |job|
    solar_measurements = SolarMeasurements.new()
    opendtu_measures = OpenDTUMeterClient.new()

    split = solar_split(solar_measurements.solar_watts_current,
                        opendtu_measures.power_watts,
                        opendtu_measures.yield_day)
    $solar_watts_roof        = split[:roof_w]
    $solar_watts_balcony     = split[:balcony_w]
    update_balcony_kwh(opendtu_measures)
    $solar_watts_combined    = split[:combined_w]

    reset_solar_peak_meter()
    set_solar_current_peak(solar_measurements.solar_watts_current)

    send_event('wattmetersolar', { value: $solar_watts_combined })
    send_event('solar_peak_meter', { value: $solar_peak_of_the_day })
    report_solar($solar_watts_combined)
  end
end

def reset_solar_peak_meter()
  if is_new_day()
    $solar_peak_of_the_day = 0
  end
end

def set_solar_current_peak(current_watts)
  if $solar_peak_of_the_day < current_watts
    $solar_peak_of_the_day = current_watts
  end
end

def report_solar(solar_watts_current)
  reporter = InfluxExporter.new()
  hash = {
           name: 'wattmeter_solar',
           tags: {meter_type: 'solar'},
           fields: {solar_watts_current: solar_watts_current.to_f},
         }
  reporter.send_data(hash)
end

require 'ostruct'
require_relative 'grid_watts'
require_relative 'meter_helper/day_counter_state'

# Tageswerte (kWh seit 00:00) aus den Globals der einzelnen Jobs für den Payload.
# Ein Eingang zählt nur, wenn sein Perioden-Key heute ist: War vzlogger oder die Powerwall
# über Mitternacht offline, stehen in den Globals noch die Summen von gestern (dann nil).
def energyflow_daily_kwh(now = Time.now)
  today   = now.strftime('%Y-%m-%d')
  supply  = grid_day_kwh(defined?($kwh_supply_current_day) ? $kwh_supply_current_day : nil, today)
  feed    = grid_day_kwh(defined?($kwh_feed_current_day) ? $kwh_feed_current_day : nil, today)
  roof    = defined?($solar_kwh_current_day)   ? kwh_or_nil($solar_kwh_current_day)   : nil
  balcony = defined?($balcony_kwh_current_day) ? kwh_or_nil($balcony_kwh_current_day) : nil
  bat_out = day_counter_kwh_today(:bat_out, defined?($battery_out_kwh_current_day) ? $battery_out_kwh_current_day : nil, now)
  bat_in  = day_counter_kwh_today(:bat_in,  defined?($battery_in_kwh_current_day)  ? $battery_in_kwh_current_day  : nil, now)
  {
    solar_kwh:    roof,
    grid_kwh:     supply,
    heatpump_kwh: defined?($heatpump_kwh_current_day) ? kwh_or_nil($heatpump_kwh_current_day) : nil,
    balcony_kwh:  balcony,
    house_kwh:    house_kwh_today(supply, roof, balcony, feed, bat_out, bat_in)
  }
end

# Bezug/Einspeisung starten mit 0.0 und bleiben es, solange der Netz-Tagesjob nicht
# initialisiert ist (z.B. vzlogger nicht erreichbar); nach Mitternacht bleiben sie bis zum
# nächsten Rollover auf dem Stand von gestern. In beiden Fällen nil statt eines falschen Werts.
def grid_day_kwh(value, today)
  ready = defined?($day_state_initialized) && $day_state_initialized == true &&
          defined?($day_period_key) && $day_period_key == today
  ready ? kwh_or_nil(value) : nil
end

# Tageswert eines Tageszählers (Wallbox, Batterie) nur, wenn sein Startwert von heute ist.
def day_counter_kwh_today(name, value, now = Time.now)
  day_counter_key(name, now) == now.strftime('%Y-%m-%d') ? kwh_or_nil(value) : nil
end

# Wallbox-Werte für den Payload; nil, wenn der letzte Abruf nicht erfolgreich war.
def energyflow_wallbox(now = Time.now)
  return nil unless defined?($wallbox_reachable) && $wallbox_reachable == true

  OpenStruct.new(
    watts:             defined?($wallbox_watts) ? $wallbox_watts.to_f : 0.0,
    kwh_today:         day_counter_kwh_today(:wallbox, defined?($wallbox_kwh_current_day) ? $wallbox_kwh_current_day : nil, now),
    vehicle_connected: defined?($wallbox_vehicle_connected) ? $wallbox_vehicle_connected == true : false,
    reachable:         true
  )
end

# Tagesverbrauch des Hauses aus Zählerständen: Bezug + Dach + Balkon − Einspeisung
# + Batterie-Entladung − Batterie-Ladung, auf >= 0 begrenzt. Die Wallbox hängt hinter dem
# Netzzähler und steckt schon im Bezug. nil, wenn ein Eingang fehlt (Widget zeigt "–").
def house_kwh_today(supply_kwh, roof_kwh, balcony_kwh, feed_kwh, bat_out_kwh, bat_in_kwh)
  inputs = [supply_kwh, roof_kwh, balcony_kwh, feed_kwh, bat_out_kwh, bat_in_kwh]
  return nil if inputs.any?(&:nil?)

  total = supply_kwh + roof_kwh + balcony_kwh - feed_kwh + bat_out_kwh - bat_in_kwh
  [total, 0].max.to_f.round(1)
end

# Unbekannter kWh-Wert (nil, z.B. veraltete YouLess-Daten) bleibt nil,
# damit das Widget "–" statt einer falschen 0 anzeigt.
def kwh_or_nil(value)
  value.nil? ? nil : value.to_f
end

# Anteile der Quellen am Hausverbrauch in Prozent (Summe 100 oder alle 0).
# battery_w: positiv = Laden, negativ = Entladen.
def house_source_shares(solar_w, grid_supply_w, grid_feed_w, battery_w)
  charge    = [battery_w.to_f, 0].max
  discharge = [-battery_w.to_f, 0].max
  parts = {
    solar:   [solar_w.to_f - grid_feed_w.to_f - charge, 0].max,
    grid:    [grid_supply_w.to_f, 0].max,
    battery: discharge
  }
  total = parts.values.sum
  return { solar: 0, grid: 0, battery: 0 } if total <= 0

  shares = parts.transform_values { |v| (v * 100.0 / total).round }
  # Rundungsrest auf den größten Anteil schlagen, damit die Summe genau 100 ist
  largest = shares.max_by { |_, v| v }.first
  shares[largest] += 100 - shares.values.sum
  shares
end

# Extracted for testability — takes duck-typed client objects.
# wallbox (optional): watts, kwh_today, vehicle_connected, reachable; nil = nicht erreichbar.
def build_energyflow_payload(grid, solar, powerwall, heating, wallbox = nil)
  solar_w       = solar.solar_watts_current.to_f
  grid_supply_w = (grid.grid_supply_current * 1000).round(0)
  grid_feed_w   = (grid.grid_feed_current * 1000).round(0)
  battery_w     = powerwall.power_watts.to_f
  heatpump_w    = heating.heating_watts_current.to_f

  # Dach/Balkon: ohne Aufteilung gilt alles als Dach; -1 (Parse-Fehler) wird auf 0 begrenzt
  roof_raw    = solar.respond_to?(:roof_watts) && !solar.roof_watts.nil? ? solar.roof_watts.to_f : solar_w
  balcony_raw = solar.respond_to?(:balcony_watts) && !solar.balcony_watts.nil? ? solar.balcony_watts.to_f : 0.0
  roof_w      = [roof_raw, 0].max
  balcony_w   = [balcony_raw, 0].max

  # positive = Bezug (supply from grid), negative = Einspeisung (feed into grid)
  grid_w = grid_supply_w - grid_feed_w

  # Batterie: positiv = Laden, negativ = Entladen
  battery_charge    = [battery_w, 0].max
  battery_discharge = [-battery_w, 0].max
  # Hausverbrauch wie current_consumption (grid_watts.rb): Laden der Powerwall zählt nicht.
  # Das Auto hängt hinter dem Netzzähler und steckt bereits im Bezug: nicht addieren
  house_w = current_consumption(solar_w, grid_supply_w, grid_feed_w, battery_w)

  shares = house_source_shares(solar_w, grid_supply_w, grid_feed_w, battery_w)
  car_reachable = !wallbox.nil? && wallbox.reachable == true

  {
    solar_w:     solar_w.round(0),
    grid_w:      grid_w,
    battery_w:   battery_w.round(0),
    battery_soc: powerwall.soc_percent,
    house_w:     house_w.round(0),
    heatpump_w:  heatpump_w.round(0),
    roof_w:      roof_w.round(0),
    balcony_w:   balcony_w.round(0),
    grid_supply_w:       grid_supply_w,
    grid_feed_w:         grid_feed_w,
    battery_charge_w:    battery_charge.round(0),
    battery_discharge_w: battery_discharge.round(0),
    car_w:         car_reachable ? wallbox.watts.to_f.round(0) : nil,
    car_kwh:       car_reachable ? wallbox.kwh_today : nil,
    car_connected: car_reachable ? wallbox.vehicle_connected == true : false,
    car_reachable: car_reachable,
    share_solar:   shares[:solar],
    share_grid:    shares[:grid],
    share_battery: shares[:battery]
  }
end

if defined?(SCHEDULER)
  # Reads live values from globals set by individual jobs (grid_watts, solar_watts,
  # heating_watts, powerwall) — no own HTTP calls to avoid duplicate connections
  # and race conditions on shared class state (@@last_values, @@auth_token).
  SCHEDULER.every '3s', :first_in => 0, :overlap => false do |job|
    grid      = OpenStruct.new(
      grid_supply_current: defined?($grid_supply_kw)          ? $grid_supply_kw.to_f          : 0.0,
      grid_feed_current:   defined?($grid_feed_kw)            ? $grid_feed_kw.to_f            : 0.0
    )
    solar     = OpenStruct.new(
      solar_watts_current: defined?($solar_watts_combined)    ? $solar_watts_combined.to_f    : 0.0,
      roof_watts:          defined?($solar_watts_roof)        ? $solar_watts_roof.to_f        : nil,
      balcony_watts:       defined?($solar_watts_balcony)     ? $solar_watts_balcony.to_f     : nil
    )
    powerwall = OpenStruct.new(
      power_watts:         defined?($powerwall_battery_power) ? $powerwall_battery_power.to_f : 0.0,
      soc_percent:         defined?($powerwall_soc_percent)   ? $powerwall_soc_percent.to_f   : 0.0
    )
    heating   = OpenStruct.new(
      heating_watts_current: defined?($heating_watts_current) ? $heating_watts_current.to_f   : 0.0
    )

    now = Time.now
    payload = build_energyflow_payload(grid, solar, powerwall, heating, energyflow_wallbox(now))
    payload.merge!(energyflow_daily_kwh(now))
    send_event('energyflow', payload)
  rescue => e
    puts "[EnergyFlow] Error: #{e.message}"
  end
end

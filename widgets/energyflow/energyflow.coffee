class Dashing.Energyflow extends Dashing.Widget

  THRESHOLD = 50    # Watts below which a flow is considered inactive
  FLOWS = ['balcony-roof', 'roof-house', 'grid-house', 'house-heatpump', 'house-battery', 'house-car']
  HOUSE_CIRCUMFERENCE = 2 * Math.PI * 62   # Haus-Ring r=62

  # Unicode chars from Climacons-Font (matches climacons-font.css index mapping)
  CLIMACON_TO_CHAR =
    32: '\ue028'  # Sonne
    26: '\ue000'  # Wolke + Sonne
    20: '\ue01b'  # Nebel
    12: '\ue006'  # Regen
    11: '\ue006'  # Regenschauer
    9:  '\ue00c'  # Nieselregen
    18: '\ue00f'  # Schneeregen
    16: '\ue018'  # Schnee
    17: '\ue012'  # Schneekörner
    6:  '\ue015'  # Gewitter

  constructor: ->
    super
    # Register for weather_temperature events before the SSE URL is built.
    # Smashing filters SSE by Dashing.widgets keys (built at layout ready),
    # which fires AFTER ready: — so we register here in the constructor instead.
    Dashing.widgets['weather_temperature'] ||= []
    Dashing.widgets['weather_temperature'].push(@)

  ready: ->
    # Initial state: all flows inactive, house ring empty
    @setFlow(name, 0, false) for name in FLOWS
    @setHouseShares(0, 0, 0)

  onData: (data) ->
    return unless data

    # Route weather events — they share onData since we registered for both
    if data.id == 'weather_temperature'
      @updateWeather(data)
      return

    # ─── Knoten-Werte ────────────────────────────────────────
    @setText('val-roof',         @fmtW(data.roof_w))
    @setText('val-roof-kwh',     @fmtKwh(data.solar_kwh))
    @setText('val-balcony',      @fmtW(data.balcony_w))
    @setText('val-balcony-kwh',  @fmtKwh(data.balcony_kwh))
    @setText('val-grid-in',      @fmtW(data.grid_supply_w))
    @setText('val-grid-out',     @fmtW(data.grid_feed_w))
    @setText('val-grid-kwh',     @fmtKwh(data.grid_kwh))
    @setText('val-house',        @fmtW(data.house_w))
    @setText('val-house-kwh',    @fmtKwh(data.house_kwh))
    @setText('val-heatpump',     @fmtW(data.heatpump_w))
    # heatpump_kwh ist null, wenn die YouLess-Tagesdaten veraltet sind → "–"
    @setText('val-heatpump-kwh', @fmtKwh(data.heatpump_kwh))
    @setText('val-soc',          if data.battery_soc? then "#{Math.round(data.battery_soc)}%" else '–%')
    @setText('val-battery-in',   @fmtW(data.battery_charge_w))
    @setText('val-battery-out',  @fmtW(data.battery_discharge_w))
    @updateCar(data)

    # ─── Flüsse (Pfadrichtung = Namensrichtung) ──────────────
    # Kette Balkon → Dach → Haus: die Linie Dach→Haus trägt beide PV-Quellen
    @setFlow('balcony-roof', data.balcony_w, false)
    @setFlow('roof-house',   (data.roof_w or 0) + (data.balcony_w or 0), false)
    # Netz: Bezug vorwärts (Netz → Haus), Einspeisung rückwärts (Haus → Netz)
    if (data.grid_supply_w or 0) >= THRESHOLD
      @setFlow('grid-house', data.grid_supply_w, false)
    else
      @setFlow('grid-house', data.grid_feed_w, true)
    @setFlow('house-heatpump', data.heatpump_w, false)
    # Batterie: Laden vorwärts (Haus → Batterie), Entladen rückwärts (Batterie → Haus)
    if (data.battery_charge_w or 0) >= THRESHOLD
      @setFlow('house-battery', data.battery_charge_w, false)
    else
      @setFlow('house-battery', data.battery_discharge_w, true)
    @setFlow('house-car', (if data.car_reachable then data.car_w else 0), false)

    # ─── Haus-Ring: Quellen-Anteile (Prozent) ────────────────
    @setHouseShares(data.share_solar, data.share_grid, data.share_battery)

  # Auto: nicht erreichbar → "– W"/"– kWh"; nicht verbunden → "nicht verbunden",
  # Tagessumme bleibt sichtbar. In beiden Fällen wird der Knoten abgedunkelt.
  updateCar: (data) ->
    reachable = data.car_reachable == true
    connected = reachable and data.car_connected == true
    valEl = @node.querySelector('#val-car')
    if reachable and not connected
      @setText('val-car', 'nicht verbunden')
      valEl?.classList.add('note')
    else
      @setText('val-car', if reachable then @fmtW(data.car_w) else '– W')
      valEl?.classList.remove('note')
    @setText('val-car-kwh', if reachable then @fmtKwh(data.car_kwh) else '– kWh')
    @node.querySelector('#node-car')?.classList.toggle('dimmed', not connected)

  # Aktiviert den wandernden Punkt eines Flusses ab THRESHOLD Watt.
  # reverse: Punkt läuft gegen die Pfadrichtung (keyPoints 1;0).
  # Tempo wie früher setSpeed: 0,6 s bei ≥ 4800 W … 3,0 s bei 0 W.
  setFlow: (name, watts, reverse) ->
    w = Math.abs(watts or 0)
    active = w >= THRESHOLD
    @node.querySelector("#flow-#{name}")?.classList.toggle('active', active)
    dot = @node.querySelector("#dot-#{name}")
    return unless dot
    dot.classList.toggle('active', active)
    return unless active
    anim = dot.querySelector('animateMotion')
    return unless anim
    keyPoints = if reverse then '1;0' else '0;1'
    dur = "#{Math.max(0.6, 3.0 - (w / 2000.0)).toFixed(1)}s"
    # Nur bei Änderung setzen, sonst springt die Animation bei jedem Update
    anim.setAttribute('keyPoints', keyPoints) unless anim.getAttribute('keyPoints') == keyPoints
    anim.setAttribute('dur', dur) unless anim.getAttribute('dur') == dur

  # Segmente des Haus-Rings: Länge = Anteil × Umfang, aneinandergereiht ab oben
  # (die Gruppe ist um -90° gedreht; negativer Offset schiebt im Uhrzeigersinn weiter).
  setHouseShares: (solar, grid, battery) ->
    offset = 0
    for [cls, share] in [['solar', solar], ['grid', grid], ['battery', battery]]
      seg = @node.querySelector("#node-house .house-seg.#{cls}")
      continue unless seg
      len = Math.max(0, Math.min(100, share or 0)) / 100 * HOUSE_CIRCUMFERENCE
      seg.setAttribute('stroke-dasharray', "#{len.toFixed(1)} #{HOUSE_CIRCUMFERENCE.toFixed(1)}")
      seg.setAttribute('stroke-dashoffset', (-offset).toFixed(1))
      offset += len

  fmtW: (v) ->
    if v? and isFinite(v) then "#{Math.round(v)} W" else '– W'

  fmtKwh: (v) ->
    if v? and isFinite(v) then "#{Number(v).toFixed(1)} kWh" else '– kWh'

  # Safely update SVG text content by element ID
  setText: (id, text) ->
    el = @node.querySelector("##{id}")
    el.textContent = text if el

  updateWeather: (data) ->
    @setText('weather-icon', CLIMACON_TO_CHAR[data.climacon_code] or '?')
    @setText('weather-temp', "#{data.current}°")
    @setText('weather-wind', "≈ #{data.wind_speed} km/h")
    @setText('fc1-day',  data.forecast1_day)
    @setText('fc1-icon', CLIMACON_TO_CHAR[data.forecast1_climacon] or '?')
    @setText('fc1-temp', data.forecast1)
    @setText('fc2-day',  data.forecast2_day)
    @setText('fc2-icon', CLIMACON_TO_CHAR[data.forecast2_climacon] or '?')
    @setText('fc2-temp', data.forecast2)

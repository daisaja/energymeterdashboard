# EnergyFlow im HA-Stil – Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/energyflow` bekommt sieben Knoten (Dach, Balkon, Netz, Haus, WP, Batterie, Auto) im Stil der Home-Assistant-Karte „Power Flow Card Plus“, mit Live-Daten der Tesla-Wallbox inklusive Tagessumme.

**Architecture:** Ein neuer Client liest die lokale API des Wall Connector Gen 3. Ein neuer Job setzt Wallbox-Globals und führt die Tagessumme mit persistiertem Startwert. `solar_watts.rb` weist Dach und Balkon getrennt aus. `build_energyflow_payload` liefert alle Werte plus Quellen-Anteile des Hauses. Das Widget (SVG, CoffeeScript, SCSS) wird neu gezeichnet.

**Tech Stack:** Ruby (lokal 4.0, CI 3.4, Docker 3.3), Smashing, HTTParty, Minitest 6 + WebMock, CoffeeScript, SVG.

**Spec:** `docs/superpowers/specs/2026-12-13-energyflow-ha-style-design.md`

## Global Constraints

- Tests: `bundle exec ruby -Itest test/unit_test.rb`. Neue Testdateien in `test/unit_test.rb` per `require_relative` eintragen.
- Minitest 6: kein `Time.stub`. Zeitabhängige Funktionen bekommen `now = Time.now` als letzten Parameter.
- Job-Dateien, die Tests laden, kapseln `SCHEDULER.every` in `if defined?(SCHEDULER)`.
- Clients: HTTParty, `begin/rescue` mit Fallback, `@@last_values` für den letzten erfolgreichen Abruf (Muster: `jobs/meter_helper/opendtu_meter_client.rb`).
- Rollover-Regeln (Notiz „State-Persistenz“): Perioden-Key `'%Y-%m-%d'`, `rollover_due?(tracked, current, *readings)` aus `jobs/meter_helper/grid_meter_client.rb:98`; ein Zählerstand ≤ 0 oder nil wird nie Startwert; gespeicherte Startwerte ≤ 0 werden beim Laden verworfen.
- `$solar_watts_combined` behält seine Bedeutung (SMA + OpenDTU).
- Jedes Widget erbt direkt von `Dashing.Widget` (`test/widgets_test.rb`).
- viewBox `0 0 760 445`, keine negativen y-Werte. Wetter-Panel bleibt bei `translate(548,0)`.
- Aktiv-Schwelle für Flüsse: 50 W.
- Neue Umgebungsvariable: `WALL_CONNECTOR_HOST` (lokal `192.168.178.172`).
- Commits mit `git -c user.email=daisaja@gmx.de commit`, Nachricht endet mit `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **`WALL_CONNECTOR_HOST` fehlt (Synology vor dem Nachtragen):** Kein Absturz, kein Netzwerkaufruf an `http:///`, Knoten zeigt „–“. → Test in Task 1.
2. **Wallbox um Mitternacht offline:** Der Startwert wird beim ersten erfolgreichen Abruf nachgeholt, die Tagessumme ist nie negativ. → Test in Task 2.
3. **Alte `state.json` ohne Wallbox-Keys, und Tagesjob schreibt den State:** Laden klappt, und das Speichern durch den Netz-Tagesjob verliert die Wallbox-Keys nicht. → Tests in Task 2.
4. **Nacht (alle Quellen 0) oder Messrauschen (Einspeisung + Laden > Solar):** Keine Division durch 0, kein negativer Anteil, Anteile summieren zu 100 oder sind alle 0. → Tests in Task 4.
5. **Auto steckt, lädt nicht, Wallbox meldet Restströme:** Leistung 0 W, solange das Schütz offen ist. → Test in Task 1.

---

### Task 1: Wallbox-Client

**Files:**
- Create: `jobs/meter_helper/wall_connector_client.rb`
- Create: `test/wall_connector_client_test.rb`
- Modify: `test/test_helper.rb` (`ENV['WALL_CONNECTOR_HOST'] = '192.168.178.180'`), `test/unit_test.rb`, `env.exports` (`export WALL_CONNECTOR_HOST=192.168.178.172`), `CLAUDE.md` (Abschnitt „Required Environment Variables“ und „Meter Clients“), lokale `.env` (nicht committen, ist ignoriert)

**Interfaces:**
- Produces: `class WallConnectorClient` mit `initialize` (ruft sofort ab, wie `OpenDTUMeterClient`) und `attr_reader :power_watts, :session_kwh, :lifetime_kwh, :vehicle_connected, :charging, :reachable`.
  - `power_watts` Float ≥ 0, `session_kwh` Float, `lifetime_kwh` Float oder nil, `vehicle_connected`/`charging`/`reachable` Boolean.

- [ ] **Step 1: Failing Tests schreiben** in `test/wall_connector_client_test.rb`. URLs `http://192.168.178.180/api/1/vitals` und `/api/1/lifetime`. Fixture „steckt, lädt nicht“ = die echte Antwort aus der Spec (Abschnitt Datenseite), `lifetime` = `{"energy_wh":4224262}`.
  - `test_idle_vehicle_connected`: `power_watts == 0.0`, `session_kwh == 22.4761` (auf 4 Stellen gerundet oder `assert_in_delta 22.476, 0.001`), `lifetime_kwh == 4224.262`, `vehicle_connected == true`, `charging == false`, `reachable == true`.
  - `test_charging_three_phase`: `contactor_closed: true`, `voltageA_v/B/C: 230.0`, `currentA_a/B/C: 16.0` → `power_watts == 11040.0`.
  - `test_idle_with_residual_current_is_zero`: `contactor_closed: false`, alle Spannungen 230.0, Ströme 0.3 → `power_watts == 0.0` (Review Focus 5).
  - `test_below_threshold_is_zero`: `contactor_closed: true`, eine Phase 230 V × 0.2 A → `power_watts == 0.0`.
  - `test_unreachable_without_last_values`: `@@last_values` leeren, `to_raise(Errno::EHOSTUNREACH)` → `reachable == false`, `power_watts == 0.0`, `lifetime_kwh.nil?`.
  - `test_unreachable_keeps_last_values`: erst erfolgreich, dann Fehler → letzte Werte bleiben, `reachable == false`.
  - `test_missing_host_env`: `ENV['WALL_CONNECTOR_HOST']` temporär löschen (im `ensure` zurücksetzen) → kein Request (WebMock würde bei einem Request werfen), `reachable == false` (Review Focus 1).
  - `test_lifetime_zero_is_nil`: `energy_wh: 0` → `lifetime_kwh.nil?`.

- [ ] **Step 2: Tests laufen lassen, Fehlschlag sehen**
  Run: `bundle exec ruby -Itest test/wall_connector_client_test.rb`
  Expected: FAIL (`cannot load such file` bzw. `uninitialized constant WallConnectorClient`)

- [ ] **Step 3: `WallConnectorClient` implementieren.** Leistung = Σ `voltageX_v * currentX_a` für X in A, B, C, aber nur bei `contactor_closed`; Ergebnis < 50 → 0.0; auf ganze Watt runden. Fehlermeldungen im Stil `[WallConnector] Verbindung zu #{host} fehlgeschlagen: Gerät nicht erreichbar`. Leerer oder fehlender Host: nicht abrufen, `reachable = false`, letzte Werte wiederherstellen.

- [ ] **Step 4: Tests laufen lassen**
  Run: `bundle exec ruby -Itest test/unit_test.rb`
  Expected: alle grün, inklusive der neuen Tests.

- [ ] **Step 5: Commit** `feat: Client für den Tesla Wall Connector (lokale API)`

---

### Task 2: Wallbox-Job mit Tagessumme

**Files:**
- Create: `jobs/wall_connector.rb`
- Create: `test/wall_connector_job_test.rb`
- Modify: `jobs/grid_consumption_per_day.rb:96-104` (`current_day_state` um zwei Keys ergänzen), `test/unit_test.rb`

**Interfaces:**
- Consumes: `WallConnectorClient` (Task 1), `StateManager.load`, `save_all_state(now)`, `rollover_due?`.
- Produces:
  - Globals: `$wallbox_watts` (Float), `$wallbox_kwh_current_day` (Float, 1 Nachkommastelle, oder nil), `$wallbox_vehicle_connected` (Boolean), `$wallbox_reachable` (Boolean). Interne Globals: `$wallbox_day_key` (String oder nil), `$wallbox_day_baseline` (Float oder nil), `$wallbox_state_loaded` (Boolean).
  - `wallbox_kwh_today(lifetime_kwh, now = Time.now) -> Float | nil` in `jobs/wall_connector.rb`.
  - `current_day_state` enthält zusätzlich `'wallbox_date' => $wallbox_day_key` und `'wallbox_baseline' => $wallbox_day_baseline`.

- [ ] **Step 1: Failing Tests schreiben** in `test/wall_connector_job_test.rb`. Setup wie `test/grid_consumption_per_day_test.rb` (tmp `STATE_FILE`, Day/Month initialisiert, `$wallbox_*` zurücksetzen).
  - `test_first_call_sets_baseline_and_returns_zero`: ohne State, `wallbox_kwh_today(4224.262, Time.new(2026,12,13,14,0))` → `0.0`, `$wallbox_day_key == '2026-12-13'`, `$wallbox_day_baseline == 4224.262`.
  - `test_accumulates_during_day`: danach `wallbox_kwh_today(4230.0, …14:30)` → `5.7`.
  - `test_rollover_at_midnight`: Startwert vom 13.12., Aufruf am 14.12. 00:00:05 mit 4240.0 → `0.0`, neuer Startwert 4240.0.
  - `test_restores_baseline_from_state`: `state.json` mit `day.wallbox_date == '2026-12-13'`, `wallbox_baseline == 4200.0` (plus gültige übrige day/month/year-Keys) → `wallbox_kwh_today(4224.262, …)` → `24.3`.
  - `test_ignores_stale_or_invalid_state`: `wallbox_date` von gestern bzw. `wallbox_baseline == 0` → Startwert = aktueller Zählerstand, Ergebnis `0.0`.
  - `test_old_state_without_wallbox_keys`: `state.json` ohne Wallbox-Keys → kein Fehler, Startwert = aktueller Zählerstand (Review Focus 3).
  - `test_nil_or_zero_reading_never_becomes_baseline`: `wallbox_kwh_today(nil, …)` und `(0.0, …)` → `nil`, `$wallbox_day_baseline.nil?` bleibt.
  - `test_catch_up_after_offline_at_midnight`: Startwert vom 13.12., am 14.12. zuerst `nil` (offline) → `nil`; dann 4250.0 um 07:00 → `0.0`, Startwert 4250.0 (Review Focus 2).
  - `test_never_negative`: Startwert 4300.0, Zählerstand 4299.0 → `0.0`.
  - `test_day_job_save_keeps_wallbox_keys`: `$wallbox_day_key`/`$wallbox_day_baseline` setzen, `save_all_state(now)`, `StateManager.load['day']['wallbox_baseline'] == 4224.262` (Review Focus 3).

- [ ] **Step 2: Tests laufen lassen, Fehlschlag sehen**
  Run: `bundle exec ruby -Itest test/wall_connector_job_test.rb`
  Expected: FAIL (`undefined method 'wallbox_kwh_today'`)

- [ ] **Step 3: `wallbox_kwh_today` implementieren und `current_day_state` ergänzen.** Ablauf: beim ersten Aufruf State einmal laden (`$wallbox_state_loaded`), gültigen Startwert von heute übernehmen. Dann `rollover_due?($wallbox_day_key, today, lifetime_kwh)` → Startwert = `lifetime_kwh`, Key = heute, `save_all_state(now)`. Fehlt der Startwert und ist der Zählerstand gültig → nachholen, ebenfalls speichern. Rückgabe `[lifetime_kwh - baseline, 0].max.round(1)` oder nil. Den Scheduler-Block (alle 5 s, `:overlap => false`) in `if defined?(SCHEDULER)`: Client abfragen, die vier Globals setzen.

- [ ] **Step 4: Tests laufen lassen**
  Run: `bundle exec ruby -Itest test/unit_test.rb`
  Expected: alle grün, auch `grid_consumption_per_day_test.rb`.

- [ ] **Step 5: Commit** `feat: Wallbox-Job mit Tagessumme und persistiertem Startwert`

---

### Task 3: Dach und Balkon getrennt

**Files:**
- Modify: `jobs/solar_watts.rb` (Scheduler in `if defined?(SCHEDULER)` kapseln, Hilfsfunktion extrahieren)
- Create: `test/solar_watts_test.rb`; Modify: `test/unit_test.rb`

**Interfaces:**
- Produces: `solar_split(roof_watts, balcony_watts, balcony_yield_day_wh) -> { roof_w: Float, balcony_w: Float, combined_w: Float, balcony_kwh: Float }` (balcony_kwh = Wh / 1000, 2 Nachkommastellen). Globals `$solar_watts_roof`, `$solar_watts_balcony`, `$balcony_kwh_current_day`; `$solar_watts_combined` unverändert = Summe.

- [ ] **Step 1: Failing Tests** in `test/solar_watts_test.rb`: `solar_split(1800.0, 400.0, 144)` → `roof_w 1800.0`, `balcony_w 400.0`, `combined_w 2200.0`, `balcony_kwh 0.14`; `solar_split(0.0, 0.0, 0)` → alles 0.0. Laden der Datei darf keinen `SCHEDULER`-Fehler werfen.
- [ ] **Step 2: Fehlschlag sehen** — Run: `bundle exec ruby -Itest test/solar_watts_test.rb` — Expected: FAIL (`NameError: SCHEDULER` oder `undefined method 'solar_split'`)
- [ ] **Step 3: Implementieren.** Im Scheduler-Block `solar_split` mit `solar_measurements.solar_watts_current`, `opendtu_measures.power_watts`, `opendtu_measures.yield_day` aufrufen und die vier Globals setzen. Events, Peak-Logik und InfluxDB-Export unverändert.
- [ ] **Step 4: Tests laufen lassen** — Run: `bundle exec ruby -Itest test/unit_test.rb` — Expected: alle grün
- [ ] **Step 5: Commit** `feat: Dach- und Balkon-Solar getrennt ausweisen`

---

### Task 4: Payload und Quellen-Anteile des Hauses

**Files:**
- Modify: `jobs/energyflow.rb`, `test/energyflow_test.rb`

**Interfaces:**
- Consumes: Globals aus Task 2 und 3, bestehende Globals (siehe `jobs/energyflow.rb`).
- Produces:
  - `house_source_shares(solar_w, grid_supply_w, grid_feed_w, battery_w) -> { solar: Integer, grid: Integer, battery: Integer }` in Prozent (gerundet, Summe 100 oder alle 0). Formeln aus der Spec: Solar ins Haus = max(0, solar − feed − Laden), Batterie ins Haus = Entladen, Netz ins Haus = Bezug. Rundungsrest auf den größten Anteil schlagen, damit die Summe genau 100 ist.
  - `build_energyflow_payload(grid, solar, powerwall, heating, wallbox = nil)`. `solar` darf zusätzlich `roof_watts` und `balcony_watts` haben (fehlen sie, roof = gesamt, balcony = 0). `wallbox` duck-typed: `watts`, `kwh_today`, `vehicle_connected`, `reachable`; nil = nicht erreichbar.
  - Payload-Keys (bestehende bleiben): `solar_w, grid_w, battery_w, battery_soc, house_w, heatpump_w` plus neu `roof_w, balcony_w, grid_supply_w, grid_feed_w, battery_charge_w, battery_discharge_w, car_w, car_kwh, car_connected, car_reachable, share_solar, share_grid, share_battery`. Der Scheduler-Block ergänzt wie heute `solar_kwh` (= Dach), `grid_kwh`, `heatpump_kwh` sowie neu `balcony_kwh`. `car_w`/`car_kwh` sind nil, wenn nicht erreichbar.

- [ ] **Step 1: Failing Tests** in `test/energyflow_test.rb` (bestehende Tests bleiben unverändert grün):
  - `test_shares_solar_only`: `house_source_shares(2400, 0, 0, 0)` → `{solar: 100, grid: 0, battery: 0}`.
  - `test_shares_mixed`: Solar 1000, Bezug 500, Einspeisung 0, Batterie −500 → `{solar: 50, grid: 25, battery: 25}`.
  - `test_shares_night_all_zero`: alles 0 → `{solar: 0, grid: 0, battery: 0}` (Review Focus 4).
  - `test_shares_noise_clamped`: Solar 100, Einspeisung 80, Laden 50, Bezug 300 → solar 0, grid 100, battery 0 (Review Focus 4).
  - `test_shares_sum_to_100`: Solar 333, Bezug 333, Entladen 334 → Summe 100.
  - `test_payload_roof_and_balcony`: Solar-Objekt mit `solar_watts_current: 2200, roof_watts: 1800, balcony_watts: 400` → `roof_w 1800`, `balcony_w 400`, `solar_w 2200`.
  - `test_payload_grid_and_battery_directions`: Bezug 1.0 kW, Einspeisung 0, Batterie +300 → `grid_supply_w 1000`, `grid_feed_w 0`, `battery_charge_w 300`, `battery_discharge_w 0`.
  - `test_payload_car`: Wallbox `watts: 11040, kwh_today: 5.7, vehicle_connected: true, reachable: true` → `car_w 11040`, `car_kwh 5.7`, `car_connected true`; ohne Wallbox (nil) → `car_w nil`, `car_kwh nil`, `car_reachable false`.
  - `test_payload_house_unchanged_by_car`: gleiche Eingaben mit und ohne Wallbox → gleiches `house_w`.
- [ ] **Step 2: Fehlschlag sehen** — Run: `bundle exec ruby -Itest test/energyflow_test.rb` — Expected: FAIL (`undefined method 'house_source_shares'`)
- [ ] **Step 3: Implementieren** (Funktionen oben, Scheduler-Block liest die neuen Globals mit `defined?`-Guards wie heute; Wallbox-OpenStruct nur bauen, wenn `$wallbox_reachable` gesetzt ist).
- [ ] **Step 4: Tests laufen lassen** — Run: `bundle exec ruby -Itest test/unit_test.rb` — Expected: alle grün
- [ ] **Step 5: Commit** `feat: EnergyFlow-Payload mit Wallbox, Dach/Balkon und Quellen-Anteilen`

---

### Task 5: Widget – Layout und Stil (statisch)

**Files:**
- Modify: `widgets/energyflow/energyflow.html`, `widgets/energyflow/energyflow.scss`

**Interfaces:**
- Produces (IDs, die Task 6 befüllt): Knotengruppen `#node-roof, #node-balcony, #node-grid, #node-house, #node-heatpump, #node-battery, #node-car`; Textfelder `val-roof, val-roof-kwh, val-balcony, val-balcony-kwh, val-grid-in, val-grid-out, val-grid-kwh, val-house, val-heatpump, val-heatpump-kwh, val-soc, val-battery-in, val-battery-out, val-car, val-car-kwh`; Linien `[data-flow='roof-house'|'balcony-house'|'grid-house'|'house-heatpump'|'house-battery'|'house-car']`; Haus-Segmente `.house-seg.solar|.grid|.battery`. Wetter-IDs (`weather-icon`, `weather-temp`, `weather-wind`, `fc1-*`, `fc2-*`) unverändert.

- [ ] **Step 1: SVG neu zeichnen** nach Spec-Abschnitten „Layout“, „Inhalt der Knoten“, „Farben“: Positionen aus der Spec-Tabelle, Beschriftungen außerhalb der Ringe, Ringe mit farbigem Rand und dunkler Füllung, graue Basislinien für inaktive Flüsse, Haus-Ring aus drei Segment-Kreisen (zunächst leer), Netz und Batterie mit zwei Pfeilzeilen (→/← bzw. ↓/↑). Icon fürs Auto: FontAwesome `&#xf1b9;`. Das alte `#node-solar` entfällt.
- [ ] **Step 2: Lokal starten und im Browser prüfen**
  Run: `set -a; source .env; set +a; STATE_FILE=/tmp/energymeter-state.json bundle exec smashing start -p 3031`, dann `http://localhost:3031/energyflow` bei 1920×1080 öffnen (Playwright-Screenshot).
  Expected: sieben Knoten, nichts überlappt (besonders Balkon ↔ Wetter-Panel), nichts abgeschnitten, keine Fehler in der Browser-Konsole außer `favicon.ico`.
- [ ] **Step 3: Tests** — Run: `bundle exec ruby -Itest test/unit_test.rb` — Expected: alle grün (`widgets_test.rb`)
- [ ] **Step 4: Commit** `style: EnergyFlow-Layout mit sieben Knoten im HA-Stil`

---

### Task 6: Widget – Werte, Punkte und Haus-Ring (dynamisch)

**Files:**
- Modify: `widgets/energyflow/energyflow.coffee`, ggf. `widgets/energyflow/energyflow.scss`

**Interfaces:**
- Consumes: Payload-Keys aus Task 4, IDs aus Task 5.

- [ ] **Step 1: `onData` umbauen.** Alle Textfelder aus dem Payload befüllen (`null` → „–“; Auto: nicht erreichbar → „– W“/„– kWh“, nicht verbunden → „nicht verbunden“ statt Watt, Knoten `#node-car` bekommt Klasse `dimmed` mit Opazität 0,4). Flüsse: aktiv ab `THRESHOLD = 50`, Richtung nach Spec-Abschnitt „Flüsse“. Wandernde Punkte statt Strichel, Geschwindigkeit wie `setSpeed` (0,6–3,0 s), Richtung umkehrbar. Haus-Segmente über `stroke-dasharray` aus `share_solar/grid/battery`, Umfang = 2π·r des Haus-Rings. Wetter-Routing im `constructor` unverändert lassen.
- [ ] **Step 2: Fälle im Browser simulieren** per `curl -X POST http://localhost:3031/widgets/energyflow -H 'Content-Type: application/json' -d '{"auth_token":"YOUR_AUTH_TOKEN", …}'`:
  (a) Mittag: Dach 1800, Balkon 400, Einspeisung 600, Batterie lädt 500, Auto lädt 11040 mit 5,7 kWh;
  (b) Nacht: Solar 0, Bezug 900, Batterie entlädt 400, Auto nicht verbunden;
  (c) Wallbox nicht erreichbar (`car_reachable: false`, `car_w: null`).
  Expected: je ein Screenshot. Richtungen der Punkte stimmen, Haus-Ring zeigt die Anteile, Auto in (b) und (c) abgedunkelt, keine Konsolenfehler.
- [ ] **Step 3: Tests** — Run: `bundle exec ruby -Itest test/unit_test.rb` — Expected: alle grün
- [ ] **Step 4: Commit** `feat: EnergyFlow zeigt Flüsse als wandernde Punkte und Quellen-Anteile im Haus-Ring`

---

### Task 7: Abschluss

- [ ] **Step 1:** Ganze Testsuite und Browser-Check mit Live-Daten (lokaler Server, alle Geräte erreichbar). Screenshots an den User.
- [ ] **Step 2:** PR anlegen (`GH_TOKEN=$(gh auth token --user daisaja) gh pr create --body-file …`). Im PR-Text den manuellen Schritt nennen: `WALL_CONNECTOR_HOST=192.168.178.172` in `/volume1/docker/energymeter/.env` auf der Synology eintragen. Außerdem den offenen Prüfpunkt aus der Spec: beim nächsten Ladevorgang kontrollieren, ob `lifetime.energy_wh` laufend steigt.
- [ ] **Step 3:** Der User prüft im Browser und merged.

---

### Task 8: Gemeinsamer Tageszähler, Batterie-Tageswerte und Haus-Tagesverbrauch

**Files:**
- Modify/Rename: `jobs/meter_helper/wallbox_day_state.rb` → `jobs/meter_helper/day_counter_state.rb` (generischer Baustein), `jobs/wall_connector.rb`, `jobs/grid_consumption_per_day.rb` (`current_day_state`), `jobs/powerwall.rb`, `jobs/energyflow.rb`
- Tests: `test/day_counter_state_test.rb` (neu), `test/wall_connector_job_test.rb` (muss unverändert grün bleiben oder nur Aufrufnamen anpassen), `test/energyflow_test.rb`, `test/unit_test.rb`

**Interfaces:**
- Produces:
  - `day_counter_kwh(name, reading, now = Time.now) -> Float | nil` für die Zähler `:wallbox`, `:bat_out`, `:bat_in`: Tagesdelta (≥ 0, 1 Nachkommastelle) mit eigenem Perioden-Key je Zähler, Rollover über `rollover_due?`, nil bei Zählerstand nil/≤ 0, Nachholen nach Ausfall, Startwert aus `state.json` nur wenn Datum heute und > 0, nach neuem Startwert `save_all_state(now)`.
  - `day_counter_state -> Hash` mit den Keys für `current_day_state`: `wallbox_date`, `wallbox_baseline` (unverändert, abwärtskompatibel) sowie `bat_out_date`, `bat_out_baseline`, `bat_in_date`, `bat_in_baseline`. Lädt vorher den gespeicherten Zustand, falls noch nicht geladen (Schutz vor dem Neustart-Race aus Task 2).
  - `wallbox_kwh_today(lifetime_kwh, now)` bleibt als dünner Wrapper (oder Aufrufer werden umgestellt), alle Wallbox-Tests bleiben grün.
  - Globals `$battery_out_kwh_current_day`, `$battery_in_kwh_current_day` (Float oder nil), gesetzt im Powerwall-Job nur bei erreichbarer Powerwall (sonst unverändert lassen).
  - `house_kwh_today(supply_kwh, roof_kwh, balcony_kwh, feed_kwh, bat_out_kwh, bat_in_kwh) -> Float | nil` in `jobs/energyflow.rb`: Summe wie im Spec-Nachtrag, ≥ 0, 1 Nachkommastelle, nil wenn ein Eingang nil. Payload-Key `house_kwh`.

- [ ] **Step 1: Failing Tests:** Tageszähler generisch (erster Aufruf, Akkumulation, Rollover, Restore, veralteter/ungültiger State, alter State ohne Keys, nil/0 nie Startwert, Nachholen nach Ausfall, nie negativ, frühes `save_all_state` löscht keinen Startwert) für `:bat_out` und mindestens einen Fall für `:bat_in`; `house_kwh_today(10.0, 3.0, 0.5, 1.0, 2.0, 1.5)` → `13.0`; mit einem nil-Eingang → nil; negatives Ergebnis → `0.0`; Payload enthält `house_kwh`.
- [ ] **Step 2: Fehlschlag sehen** — Run: `bundle exec ruby -Itest test/day_counter_state_test.rb`
- [ ] **Step 3: Implementieren** (Wallbox auf den generischen Baustein umstellen, Batterie anschließen, `house_kwh` im Energyflow-Scheduler aus `$kwh_supply_current_day`, `$solar_kwh_current_day`, `$balcony_kwh_current_day`, `$kwh_feed_current_day`, `$battery_out_kwh_current_day`, `$battery_in_kwh_current_day` berechnen).
- [ ] **Step 4: Tests** — Run: `bundle exec ruby -Itest test/unit_test.rb` — Expected: alle grün
- [ ] **Step 5: Commit** `feat: Tagesverbrauch des Hauses aus Zählerständen, gemeinsamer Tageszähler`

---

### Task 9: Widget – Kette Balkon → Dach → Haus, hellere Kreise, Haus-Tagesverbrauch

**Files:** `widgets/energyflow/energyflow.html`, `.scss`, `.coffee`

**Interfaces:**
- Consumes: Payload-Key `house_kwh` (Task 8), bestehende Keys.
- Produces: Linie `[data-flow='balcony-roof']` (ersetzt `balcony-house`), Textfeld `val-house-kwh`.

- [ ] **Step 1:** Dach nach (380, y wie bisher), Balkon nach links (x≈200); Linie Balkon→Dach, Linie Dach→Haus. Fluss `balcony-roof` aktiv nach `balcony_w`, Fluss `roof-house` nach `roof_w + balcony_w`. Kreisfüllung heller. Im Haus unter der Leistung `val-house-kwh` („x,y kWh“ bzw. „– kWh“).
- [ ] **Step 2:** Browser-Prüfung lokal bei 1920×1080 mit den Fällen (a) Mittag, (b) Nacht, (c) Wallbox nicht erreichbar und Live-Daten; nichts überlappt, Abstand zum Wetter-Panel deutlich größer, Punkte auf Balkon→Dach→Haus in richtiger Richtung.
- [ ] **Step 3: Tests** — `bundle exec ruby -Itest test/unit_test.rb` grün
- [ ] **Step 4: Commit** `style: EnergyFlow mit Kette Balkon → Dach → Haus und Haus-Tagesverbrauch`

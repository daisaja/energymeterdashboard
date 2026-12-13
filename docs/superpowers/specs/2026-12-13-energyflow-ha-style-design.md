# EnergyFlow im Home-Assistant-Stil, mit Wallbox und Balkon-Solar

Stand: 2026-12-13. Status: Entwurf, wartet auf Freigabe.

## Absicht

Das Dashboard `/energyflow` soll optisch an die Home-Assistant-Karte „Power Flow Card Plus“ angelehnt werden: farbige Ringe statt gefüllter Kreise, wandernde Punkte auf den Linien, Pfeile mit Werten für beide Richtungen. Dazu kommen zwei Knoten, die heute fehlen:

- **E-Auto** über die Tesla-Wallbox (Wall Connector Gen 3).
- **Balkon-Solar** (OpenDTU) als eigener Erzeuger. Bisher wird sie mit der Dachanlage (SMA) zu einem Wert addiert.

Der User hat dafür einen Screenshot der Power Flow Card Plus gezeigt. Gewählt wurde **Variante B**: Das Haus bleibt in der Mitte, alle Flüsse laufen sternförmig über das Haus. Nur der Stil wird HA-artig.

## Ziele

- Sieben Knoten: Dach-Solar, Balkon-Solar, Netz, Haus, Wärmepumpe, Batterie, Auto.
- HA-Stil: Ringe mit farbigem Rand auf dunklem Grund, wandernde Punkte statt Strichel, Netz und Batterie zeigen beide Richtungen mit Pfeil.
- Der Haus-Ring zeigt anteilig, woher der Strom gerade kommt (Solar, Netz, Batterie).
- Ladeleistung und Sitzungsenergie der Wallbox kommen live von der lokalen API.

## Nicht-Ziele

- Keine HA-Topologie mit Linien **zwischen** den Quellen (Variante A, verworfen).
- Keine Tesla-Cloud-API, kein Auto-Akkustand, keine Steuerung des Ladevorgangs.
- Kein InfluxDB-Export der Wallbox-Werte (kann später kommen).
- Keine Änderungen an anderen Dashboards. `$solar_watts_combined` behält seine Bedeutung (SMA + OpenDTU), weil `/p2` und InfluxDB es nutzen.

## Anti-Ziele (wäre ein Fehlschlag, auch wenn es technisch läuft)

- Ein JS-Fehler im Widget legt **alle** Dashboards lahm (siehe `test/widgets_test.rb`: Widgets erben direkt von `Dashing.Widget`).
- Knoten oder Wetter-Panel überlappen sich oder werden am Rand abgeschnitten.
- Ein Ausfall der Wallbox (nicht erreichbar) lässt den Job abstürzen oder zeigt falsche Werte statt eines klaren „–“.

## Varianten (im Gespräch abgewogen)

| Variante | Beschreibung | Abwägung |
|---|---|---|
| A: HA-Topologie | Haus rechts, Quellen links/oben/unten, eigene Linien zwischen Quellen (Solar→Netz, Solar→Batterie, Netz→Batterie) | Zeigt, wohin der Solarstrom geht, braucht aber eine neue Aufteilung der Flüsse im Job. |
| **B: Haus in der Mitte (gewählt)** | Sternförmig wie heute, sieben Knoten, HA-Look | Weniger Arbeit, bekannte Struktur. Man sieht nicht direkt, ob Solar gerade die Batterie lädt oder eingespeist wird. |

Der User hat B gewählt.

## Layout (Entscheidung von Claude, im Browser zu prüfen)

viewBox bleibt `0 0 760 445` (Kachel 4×2, siehe Notiz zur SVG-Scaling-Falle: keine negativen y-Werte).

```
 Wetter         (Dach)      (Balkon)
                    ╲         ╱
  ( Netz ) ────── ( Haus ) ────── ( WP )
                    ╱         ╲
             (Batterie)       (Auto)
```

Startwerte für die Mittelpunkte (r = Radius):

| Knoten | Position | r |
|---|---|---|
| Haus | (380, 215) | 69 |
| Netz | (90, 215) | 55–60 |
| WP | (670, 215) | 55–60 |
| Dach | (285, 70) | 55 |
| Balkon | (475, 70) | 55 |
| Batterie | (285, 375) | 55 |
| Auto | (475, 375) | 55 |

Das **Wetter-Panel wandert nach oben links** (heute oben rechts bei `translate(548,0)`), weil oben rechts sonst mit dem Balkon-Knoten kollidiert. Es ist 204 px breit und ~110 px hoch und passt über den Netz-Knoten (dessen Oberkante liegt bei y≈155). Die genauen Koordinaten darf der Builder anpassen, solange sich nichts überlappt und alles im Browser bei 1920×1080 sichtbar ist.

## Inhalt der Knoten

Die Beschriftung steht wie bei HA **außerhalb** des Rings (über oder unter dem Kreis), im Ring stehen Icon und Werte.

| Knoten | Im Ring | Datenquelle |
|---|---|---|
| Dach | Icon, Leistung W, heute kWh | SMA: `SolarMeasurements#solar_watts_current`, `$solar_kwh_current_day` (stammt nur von der SMA) |
| Balkon | Icon, Leistung W, heute kWh | OpenDTU: `power_watts`, `yield_day` (Einheit **Wh**, für die Anzeige in kWh umrechnen) |
| Netz | Icon, `→ Bezug W`, `← Einspeisung W`, Bezug heute kWh | wie heute (`$grid_supply_kw`, `$grid_feed_kw`, `$kwh_supply_current_day`) |
| Haus | Icon, Verbrauch W, Ring mit Quellen-Anteilen | Formel unverändert (`current_consumption`) |
| WP | Icon (Propeller wie heute), Leistung W, heute kWh | wie heute, „– kWh“ bei veralteten YouLess-Daten |
| Batterie | Icon, SoC %, `↓ Laden W`, `↑ Entladen W` | wie heute (`$powerwall_*`) |
| Auto | Icon, Ladeleistung W, Sitzung kWh | Wallbox, siehe unten |

**Auto ohne Fahrzeug:** Ist `vehicle_connected` false, wird der Knoten abgedunkelt (z. B. Opazität 0,4) und zeigt „nicht verbunden“ statt kWh. **Wallbox nicht erreichbar:** „– W“ / „– kWh“, Knoten abgedunkelt.

**Sitzung statt Tagessumme beim Auto** (Entscheidung von Claude): `session_energy_wh` kommt direkt von der Wallbox und braucht keinen gespeicherten Tagesstartwert. Eine Tagessumme aus dem Lebenszeit-Zähler `/api/1/lifetime` `energy_wh` wäre möglich, bräuchte aber eine weitere Baseline in `state.json` (siehe Rollover-Regeln). Kann später folgen.

## Farben (Entscheidung von Claude)

Ringe mit Strichstärke ~4 px in der Knotenfarbe, Füllung dunkel und leicht transparent, damit der graue Verlauf des Hintergrunds durchscheint. Bestehende Farben bleiben: Solar `#c8860a`, Netz `#2a6db5`, Haus `#5a5a5a`, WP `#a0522d`, Batterie `#2e7d32`. Neu: Balkon ein helleres Gelb-Orange (z. B. `#f2b233`), damit es zu Solar gehört, sich aber unterscheidet; Auto ein helles Blau (z. B. `#64a8f0`, angelehnt an HA). Auf dem dunklen Grund sind die bisherigen dunklen Töne als Strichfarbe eventuell zu schwach. Der Builder darf sie für Ringe und Punkte aufhellen, wenn sie im Browser nicht gut lesbar sind.

## Haus-Ring mit Quellen-Anteilen

Der Ring um das Haus ist in Segmente geteilt, deren Länge dem Anteil der Quellen am aktuellen Hausverbrauch entspricht. Berechnung im Job (Ruby, testbar), nicht im Widget:

- Solar ins Haus = max(0, Solar gesamt − Einspeisung − Batterie-Laden)
- Batterie ins Haus = Batterie-Entladen
- Netz ins Haus = Bezug (die Powerwall lädt nicht aus dem Netz; falls doch, wird es hier nicht abgezogen)
- Anteile = jeweiliger Wert / Summe der drei. Bei Summe 0: kein Segment, nur grauer Ring.

Farben der Segmente = Farben der Quellen (Solar, Netz, Batterie). Umsetzung z. B. über mehrere Kreise mit `stroke-dasharray`.

## Flüsse

Linien vom Haus zu jedem der sechs anderen Knoten, gerade oder leicht geschwungen (Builder). Ein Fluss ist aktiv ab 50 W (heutiger `THRESHOLD`). Auf aktiven Linien wandert ein Punkt in Flussrichtung, schneller bei mehr Leistung (Skala wie heute `setSpeed`: 0,6 s bei 5000 W bis 3,0 s bei 0 W, Builder darf anpassen). Richtungen:

- Dach → Haus, Balkon → Haus
- Netz → Haus (Bezug) oder Haus → Netz (Einspeisung)
- Haus → WP
- Haus → Batterie (Laden) oder Batterie → Haus (Entladen)
- Haus → Auto

Inaktive Linien bleiben als dezente graue Linie sichtbar.

## Datenseite

**Wallbox-Client** `jobs/meter_helper/wall_connector_client.rb`, Muster wie `opendtu_meter_client.rb`:
- Host aus `ENV['WALL_CONNECTOR_HOST']` (beim User `192.168.178.172`).
- `GET /api/1/vitals`. Leistung = Σ (voltageX_v × currentX_a) über die Phasen A, B, C. Bei offenem Schütz (`contactor_closed` false) ist das ≈ 0. Werte unter 50 W als 0 behandeln (Rauschen: im Leerlauf meldet die Wallbox ~0,3 A bei 0–6 V).
- Liefert: `power_watts`, `session_kwh` (= `session_energy_wh` / 1000), `vehicle_connected`, `charging` (= `contactor_closed`).
- `@@last_values` und `begin/rescue` wie bei den anderen Clients. Zusätzlich ein Merker, ob der letzte Abruf erfolgreich war, damit das Widget „nicht erreichbar“ zeigen kann.

Echte Antwort vom 2026-12-13 (Auto steckt, lädt nicht), als Fixture für Tests:

```json
{"contactor_closed":false,"vehicle_connected":true,"session_s":25730,"grid_v":228.6,"grid_hz":49.931,"vehicle_current_a":0.4,"currentA_a":0.0,"currentB_a":0.4,"currentC_a":0.3,"currentN_a":0.0,"voltageA_v":5.8,"voltageB_v":0.0,"voltageC_v":0.0,"relay_k1_v":11.9,"relay_k2_v":0.0,"pcba_temp_c":11.0,"handle_temp_c":7.5,"mcu_temp_c":19.5,"uptime_s":25730,"input_thermopile_uv":-238,"prox_v":0.0,"pilot_high_v":8.8,"pilot_low_v":-11.8,"session_energy_wh":22476.100,"config_status":5,"evse_state":4,"current_alerts":[],"evse_not_ready_reasons":[]}
```

Für einen Ladevorgang gibt es noch keine echte Antwort. Testdaten dafür ableiten (z. B. 3 Phasen × 230 V × 16 A ≈ 11 kW, `contactor_closed` true).

**Neuer Job** `jobs/wall_connector.rb` (alle 5 s, `:overlap => false`, `if defined?(SCHEDULER)` wie die anderen testbaren Jobs). Setzt Globals `$wallbox_watts`, `$wallbox_session_kwh`, `$wallbox_vehicle_connected`, `$wallbox_reachable`.

**`jobs/solar_watts.rb`** setzt zusätzlich `$solar_watts_roof` (SMA) und `$solar_watts_balcony` (OpenDTU) sowie `$balcony_kwh_current_day` (OpenDTU `yield_day` / 1000). `$solar_watts_combined` bleibt unverändert.

**`jobs/energyflow.rb` / `build_energyflow_payload`**: liest die neuen Globals und erweitert den Payload um Dach/Balkon getrennt, Netz Bezug/Einspeisung getrennt, Batterie Laden/Entladen getrennt, Auto-Werte und die drei Haus-Anteile. Die Keys darf der Builder neu ordnen, das Widget ist der einzige Abnehmer.

**Hausverbrauch:** Die Wallbox hängt hinter dem Netzzähler (Annahme, siehe „Offene Punkte“). Ihr Verbrauch steckt also schon im berechneten Hausverbrauch und wird **nicht** addiert, nur angezeigt.

## Tests

- TDD für Client (WebMock, Fixture oben plus Ladefall plus Fehlerfälle), Payload-Builder und Haus-Anteile. Muster: zeitabhängige Funktionen bekommen `now` als Parameter (Minitest 6 kann `Time.stub` nicht).
- `test/widgets_test.rb` muss grün bleiben.
- Frontend: Ruby-Tests laden das Widget nicht. Prüfung im Browser lokal (`set -a; source .env; set +a; STATE_FILE=/tmp/energymeter-state.json bundle exec smashing start`), Screenshots bei 1920×1080, inklusive simuliertem Ladefall per `POST /widgets/energyflow` mit `auth_token` `YOUR_AUTH_TOKEN`. Der User prüft vor dem Merge selbst im Browser.

## Rahmenbedingungen

- Smashing mit CoffeeScript, Widgets werden alphabetisch geladen, jedes erbt direkt von `Dashing.Widget`.
- Die Synology braucht `WALL_CONNECTOR_HOST` in ihrer `.env` bzw. `docker-compose.yml` (`/volume1/docker/energymeter/`). Das muss der User von Hand ergänzen, sonst bleibt der Auto-Knoten auf „nicht erreichbar“. Fehlt die Variable, darf nichts abstürzen.
- Lokale `.env` ebenfalls um `WALL_CONNECTOR_HOST=192.168.178.172` ergänzen.

## Offene Punkte

- **Wallbox hinter dem Netzzähler?** Angenommen ja (übliche Installation). Falls die Wallbox einen eigenen Zähler hat, müsste ihr Verbrauch zum Hausverbrauch addiert werden. Formel und Tests ändern sich dadurch nur an einer Stelle.

## Dem Builder überlassen

- Genaue Koordinaten, Radien, Kurvenform der Linien, Schriftgrößen.
- Technik der wandernden Punkte (`animateMotion` oder CSS `offset-path`), solange die Richtung umkehrbar ist und die Geschwindigkeit skaliert.
- Icons (FontAwesome 4 ist eingebunden: z. B. `f1b9` Auto, `f185` Sonne). Für Balkon ein unterscheidbares Icon wählen.
- Reihenfolge und Namen der Payload-Keys.

require 'httparty'

# Tesla Wall Connector Gen 3, lokale API (ohne Authentifizierung)
class WallConnectorClient
  # Fehlerstatus oder Nicht-JSON von der Wallbox-API
  class ResponseError < StandardError; end

  @@last_values = {}
  @@missing_host_logged = false

  # Unterhalb dieser Leistung (Rauschen im Leerlauf) gilt die Wallbox als nicht ladend
  NOISE_THRESHOLD_WATTS = 50
  HTTP_TIMEOUT_SECONDS = 5
  PHASES = %w[A B C].freeze

  attr_reader :power_watts, :session_kwh, :lifetime_kwh, :vehicle_connected, :charging, :reachable

  def initialize
    @host = ENV.fetch('WALL_CONNECTOR_HOST', nil)
    fetch_data_from_wall_connector
  end

  def fetch_data_from_wall_connector
    if @host.nil? || @host.strip.empty?
      # Nur einmal pro Prozess melden, sonst alle 5 s im Log
      puts "[WallConnector] WALL_CONNECTOR_HOST nicht gesetzt" unless @@missing_host_logged
      @@missing_host_logged = true
      @reachable = false
      return restore_last_values
    end

    vitals = get_json('vitals')
    lifetime = get_json('lifetime')

    @charging = vitals['contactor_closed'] == true
    @vehicle_connected = vitals['vehicle_connected'] == true
    @power_watts = calculate_power(vitals, @charging)
    @session_kwh = (vitals['session_energy_wh'].to_f / 1000).round(3)
    lifetime_kwh = lifetime['energy_wh'].to_f / 1000
    @lifetime_kwh = lifetime_kwh > 0 ? lifetime_kwh.round(3) : nil
    @reachable = true
    save_values
  rescue Errno::EHOSTUNREACH, Errno::ECONNREFUSED => e
    puts "[WallConnector] Verbindung zu #{@host} fehlgeschlagen: Gerät nicht erreichbar"
    @reachable = false
    restore_last_values
  rescue => e
    puts "[WallConnector] Fehler: #{e.message}"
    @reachable = false
    restore_last_values
  end

  def save_values
    @@last_values = {
      power_watts: @power_watts,
      session_kwh: @session_kwh,
      lifetime_kwh: @lifetime_kwh,
      vehicle_connected: @vehicle_connected,
      charging: @charging
    }
  end

  def restore_last_values
    @power_watts = @@last_values[:power_watts] || 0.0
    @session_kwh = @@last_values[:session_kwh] || 0.0
    @lifetime_kwh = @@last_values[:lifetime_kwh]
    @vehicle_connected = @@last_values[:vehicle_connected] || false
    @charging = @@last_values[:charging] || false
  end

  def to_s()
    super +
    " power_watts: #{power_watts}
    session_kwh: #{session_kwh}
    lifetime_kwh: #{lifetime_kwh}
    reachable: #{reachable}"
  end

  private

  # Wallbox hängt im WLAN: kurzer Timeout; Fehlerstatus oder Nicht-JSON gelten als Ausfall
  def get_json(endpoint)
    response = HTTParty.get("http://#{@host}/api/1/#{endpoint}", timeout: HTTP_TIMEOUT_SECONDS)
    body = response.parsed_response
    raise ResponseError, "Unerwartete Antwort von #{endpoint} (HTTP #{response.code})" unless response.success? && body.is_a?(Hash)

    body
  end

  # Σ Spannung × Strom über alle Phasen, nur bei geschlossenem Schütz
  # (im Leerlauf meldet die Wallbox Reststrom bei ~0 V)
  def calculate_power(vitals, contactor_closed)
    return 0.0 unless contactor_closed

    watts = PHASES.sum { |p| vitals["voltage#{p}_v"].to_f * vitals["current#{p}_a"].to_f }
    watts < NOISE_THRESHOLD_WATTS ? 0.0 : watts.round(0).to_f
  end
end

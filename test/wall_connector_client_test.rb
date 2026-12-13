require_relative 'test_helper'
require_relative '../jobs/meter_helper/wall_connector_client'

class WallConnectorClientTest < Minitest::Test
  VITALS_URL   = 'http://192.168.178.180/api/1/vitals'
  LIFETIME_URL = 'http://192.168.178.180/api/1/lifetime'

  # Echte Antwort vom 2026-12-13 (Auto steckt, lädt nicht)
  IDLE_VITALS = {
    'contactor_closed' => false, 'vehicle_connected' => true, 'session_s' => 25730,
    'grid_v' => 228.6, 'grid_hz' => 49.931, 'vehicle_current_a' => 0.4,
    'currentA_a' => 0.0, 'currentB_a' => 0.4, 'currentC_a' => 0.3, 'currentN_a' => 0.0,
    'voltageA_v' => 5.8, 'voltageB_v' => 0.0, 'voltageC_v' => 0.0,
    'session_energy_wh' => 22476.100, 'evse_state' => 4
  }.freeze

  def setup
    WebMock.disable_net_connect!
    WallConnectorClient.class_variable_set(:@@last_values, {})
    WallConnectorClient.class_variable_set(:@@missing_host_logged, false)
  end

  def stub_wall_connector(vitals_overrides = {}, energy_wh: 4224262)
    stub_request(:get, VITALS_URL)
      .to_return(status: 200, body: IDLE_VITALS.merge(vitals_overrides).to_json,
                 headers: { CONTENT_TYPE_JSON => APPLICATION_JSON })
    stub_request(:get, LIFETIME_URL)
      .to_return(status: 200, body: { 'energy_wh' => energy_wh }.to_json,
                 headers: { CONTENT_TYPE_JSON => APPLICATION_JSON })
  end

  def phases(volt, amp, closed)
    { 'contactor_closed' => closed,
      'voltageA_v' => volt, 'voltageB_v' => volt, 'voltageC_v' => volt,
      'currentA_a' => amp, 'currentB_a' => amp, 'currentC_a' => amp }
  end

  def test_idle_vehicle_connected
    stub_wall_connector
    wc = WallConnectorClient.new
    assert_equal(0.0, wc.power_watts)
    assert_in_delta(22.476, wc.session_kwh, 0.001)
    assert_equal(4224.262, wc.lifetime_kwh)
    assert_equal(true, wc.vehicle_connected)
    assert_equal(false, wc.charging)
    assert_equal(true, wc.reachable)
  end

  def test_charging_three_phase
    stub_wall_connector(phases(230.0, 16.0, true))
    wc = WallConnectorClient.new
    assert_equal(11040.0, wc.power_watts)
    assert_equal(true, wc.charging)
  end

  def test_idle_with_residual_current_is_zero
    stub_wall_connector(phases(230.0, 0.3, false))
    assert_equal(0.0, WallConnectorClient.new.power_watts)
  end

  def test_below_threshold_is_zero
    stub_wall_connector(phases(0.0, 0.0, true).merge('voltageA_v' => 230.0, 'currentA_a' => 0.2))
    assert_equal(0.0, WallConnectorClient.new.power_watts)
  end

  def test_unreachable_without_last_values
    stub_request(:get, VITALS_URL).to_raise(Errno::EHOSTUNREACH)
    wc = WallConnectorClient.new
    assert_equal(false, wc.reachable)
    assert_equal(0.0, wc.power_watts)
    assert_nil(wc.lifetime_kwh)
  end

  def test_unreachable_keeps_last_values
    stub_wall_connector(phases(230.0, 16.0, true))
    assert_equal(11040.0, WallConnectorClient.new.power_watts)

    WebMock.reset!
    stub_request(:get, VITALS_URL).to_raise(Errno::EHOSTUNREACH)
    wc = WallConnectorClient.new
    assert_equal(false, wc.reachable)
    assert_equal(11040.0, wc.power_watts)
    assert_equal(4224.262, wc.lifetime_kwh)
  end

  def test_http_error_keeps_last_values
    stub_wall_connector(phases(230.0, 16.0, true))
    assert_equal(11040.0, WallConnectorClient.new.power_watts)

    WebMock.reset!
    stub_request(:get, VITALS_URL).to_return(status: 500, body: '<html>Fehler</html>')
    wc = WallConnectorClient.new
    assert_equal(false, wc.reachable)
    assert_equal(11040.0, wc.power_watts)
    assert_equal(true, wc.charging)
  end

  def test_non_json_success_body_is_unreachable
    stub_request(:get, VITALS_URL).to_return(status: 200, body: '<html>', headers: { CONTENT_TYPE_JSON => 'text/html' })
    wc = WallConnectorClient.new
    assert_equal(false, wc.reachable)
    assert_nil(wc.lifetime_kwh)
  end

  def test_missing_host_env
    original = ENV['WALL_CONNECTOR_HOST']
    [nil, ''].each do |value|
      value.nil? ? ENV.delete('WALL_CONNECTOR_HOST') : ENV['WALL_CONNECTOR_HOST'] = value
      wc = WallConnectorClient.new   # WebMock würde bei einem Request werfen
      assert_equal(false, wc.reachable)
      assert_equal(0.0, wc.power_watts)
    end
  ensure
    ENV['WALL_CONNECTOR_HOST'] = original
  end

  def test_missing_host_is_logged_only_once
    original = ENV['WALL_CONNECTOR_HOST']
    ENV.delete('WALL_CONNECTOR_HOST')
    out = capture_io { 3.times { WallConnectorClient.new } }.first
    assert_equal(1, out.scan('WALL_CONNECTOR_HOST nicht gesetzt').size)
  ensure
    ENV['WALL_CONNECTOR_HOST'] = original
  end

  def test_lifetime_zero_is_nil
    stub_wall_connector({}, energy_wh: 0)
    assert_nil(WallConnectorClient.new.lifetime_kwh)
  end

  # Unerwartete Antworten lösen eine eigene Exception-Klasse aus (wird im Client gefangen)
  def test_unexpected_response_raises_response_error
    stub_request(:get, VITALS_URL).to_return(status: 500, body: '<html>Fehler</html>')
    wc = WallConnectorClient.new
    assert_operator(WallConnectorClient::ResponseError, :<, StandardError)
    error = assert_raises(WallConnectorClient::ResponseError) { wc.send(:get_json, 'vitals') }
    assert_match(/HTTP 500/, error.message)
  end
end

# Color-Sorting Conveyor with Digital Twin (IoT, UMinho 2026/27)

A miniature conveyor belt that sorts red, green and blue objects into bins (anything uncertain goes to a reject
bin), with a live 2D digital twin and a Grafana dashboard.

- Architecture and data flow: [docs/architecture.md](docs/architecture.md)
- MQTT topics and JSON messages: [docs/mqtt-spec.md](docs/mqtt-spec.md)
- Raspberry Pi setup: [docs/pi-setup.md](docs/pi-setup.md)
- Plan and day-by-day to-do: [docs/plan.md](docs/plan.md), [docs/todo.md](docs/todo.md)

## How it works

```
Nano 33 BLE Sense --USB serial--> serial_bridge.py --+
  (color sensor + ML model)                          |
                                                     v
UNO R4 WiFi  <------ MQTT ------>  Mosquitto on the Raspberry Pi  <---- sorter.py (gateway logic)
  (ultrasonic, belt, arm)                |
                                         +--> twin-ui (browser, WebSockets :9001)
                                         +--> cloud/ingest -> InfluxDB -> Grafana (laptop, Docker)
```

Per item: the UNO sees it and stops the belt, the Nano reads the color (several readings), `sorter.py` votes and
sends `divert`, the UNO moves the arm and confirms (`line/bin`), then the belt restarts and the item falls into its bin.

## Layout

```
firmware/line-controller/  UNO R4 WiFi: ultrasonic detection, belt, arm, MQTT (copy secrets.h.example -> secrets.h)
firmware/color-classifier/ Nano: APDS-9960 + logistic regression, prints JSON lines
firmware/color-station/    Nano: prints raw r,g,b,clear,proximity (for collecting the dataset)
firmware/uno-tests/        small sketches to test the belt, servo and ultrasonic separately
gateway/                   sorter.py (the sequencer) and its tests
tools/                     serial_bridge, log_colors, log_items, fake_nano, sim_publisher
ml/                        dataset (ml/data), train.py, export_c.py
cloud/                     docker-compose (Mosquitto, InfluxDB, Grafana), ingest, dashboards
twin-ui/                   index.html, the 2D digital twin
docs/, typst/              documentation and the report
```

## Run the real line

You need: UNO + belt + arm + ultrasonic, Nano on the Pi or laptop USB, Raspberry Pi, laptop. **Use a phone hotspot
(2.4 GHz) for everything**: the classroom Wi-Fi isolates devices. Find the Pi's address with `hostname -I`.

**1. One-time setup**

- Pi: follow [docs/pi-setup.md](docs/pi-setup.md) (Mosquitto with listeners 1883 and 9001, Python venv).
- UNO: copy `firmware/line-controller/secrets.h.example` to `secrets.h`, set the hotspot Wi-Fi and `MQTT_HOST` to
  the Pi's IP, flash `line-controller.ino`. Libraries: ArduinoMqttClient, ArduinoJson (v7), Servo.
- Nano: flash `firmware/color-classifier/` (`.ino` and `color_model.h` together). Library: Arduino_APDS9960.
- Check: on the Pi, `mosquitto_sub -t 'factory/#' -v` shows UNO telemetry.

**2. Start order (on the Pi, with the venv active)**

```bash
python gateway/sorter.py                              # the sequencer; also starts the belt when idle
python tools/serial_bridge.py --port /dev/ttyACM0 --host localhost    # Nano -> MQTT (always pass --port)
```

Run the bridge on the machine the Nano is plugged into. Close the Arduino Serial Monitor first: only one program can hold the port.

**3. Digital twin (laptop)**

```bash
cd twin-ui && python3 -m http.server 8000
# open http://localhost:8000/?broker=ws://<pi-ip>:9001      (?demo runs it without a broker)
```

**4. Grafana (laptop)**

```bash
cd cloud
docker compose up -d                                  # needs Docker running

cd ingest
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
MQTT_HOST=<pi-ip> python ingest.py                    # MQTT (Pi) -> InfluxDB; keep it running
```

Open http://localhost:3000 (admin / admin): dashboard **Color sorter** (provisioned automatically). "No data" usually
means Docker is off, `ingest.py` is not running, or `MQTT_HOST` is not the Pi. InfluxDB: http://localhost:8086
(admin / adminadmin, token `dev-token-change-me`, org `iot`, bucket `factory`). The Mosquitto in this compose
file is only for working without the Pi; the real line publishes to the Pi's broker.

**5. Stop**: Ctrl-C each process; `docker compose down` in `cloud/` (add `-v` to also delete the stored data).

## MQTT passwords and permissions

The Pi's broker can require a user and password, and each user only gets the topics it needs
([security/acl.conf](security/acl.conf)): `gateway`, `uno1`, `nano`, `monitor` (read-only), `admin`.

```bash
# on the Pi, in ~/IoT (copy the repo first)
sudo ./security/setup_broker.sh      # random passwords -> security/credentials.env, restarts Mosquitto
cat security/credentials.env         # GATEWAY_PASS=..., UNO1_PASS=..., NANO_PASS=..., MONITOR_PASS=..., ADMIN_PASS=...
```

Then give every client its password (the user name defaults to its role; without `MQTT_PASS` it connects anonymously):

| Client | How |
|---|---|
| `gateway/sorter.py` | `MQTT_PASS=<GATEWAY_PASS> python gateway/sorter.py` |
| `tools/serial_bridge.py`, `fake_nano.py` | `MQTT_PASS=<NANO_PASS> python tools/serial_bridge.py --port ...` |
| `cloud/ingest/ingest.py`, `tools/log_items.py` | `MQTT_PASS=<MONITOR_PASS> ...` (read-only user) |
| `tools/sim_publisher.py`, tests with `mosquitto_pub` | `MQTT_PASS=<ADMIN_PASS>` / `-u admin -P <ADMIN_PASS>` |
| UNO | in `secrets.h`: `MQTT_USER "uno1"`, `MQTT_PASS "<UNO1_PASS>"`, then reflash |
| Twin | `http://localhost:8000/?broker=ws://<pi-ip>:9001&user=monitor&pass=<MONITOR_PASS>` |

Check: `mosquitto_sub -h <pi-ip> -t 'factory/#'` (no password) must now be refused; with `-u monitor -P ...` it works.
Undo: the script prints the one-line command that restores the anonymous config. The passwords travel in clear
text until TLS is added.

## Experiments and data

```bash
# accuracy per color: put only red items on the belt, run, then repeat for green and blue (same --out file)
python tools/log_items.py --host <pi-ip> --true-color red --out report/data/run1.csv      # Ctrl-C: matrix + latency
```

## Retrain the color model

```bash
pip install -r ml/requirements.txt
# flash firmware/color-station, then collect samples per color (item at the real position, real lighting)
python tools/log_colors.py --port <port> --label red --samples 150 --out ml/data/colors.csv   # repeat per color
python ml/train.py --csv ml/data/colors.csv            # compares threshold, logistic regression, tree, MLP
python ml/export_c.py --csv ml/data/colors.csv         # rewrites firmware/color-classifier/color_model.h
# then reflash firmware/color-classifier
```

The model depends on the geometry and the light: retrain whenever the sensor mount or the lighting changes.

## Tests and development without hardware

```bash
python gateway/test_sorter.py        # sequencer logic
python cloud/ingest/test_ingest.py   # MQTT -> InfluxDB point conversion
python tools/fake_nano.py --host <pi-ip>   # stands in for the Nano (random or fixed colors)
python tools/sim_publisher.py        # full simulated device
```

## Tuning (gateway/sorter.py)

`MIN_SAMPLES`, `COLOR_TIMEOUT_S` (readings per decision), `TRAVEL_DELAY_MS` (belt time from sensor to arm),
`ARM_HOLD_MARGIN_MS`, `BELT_SPEED_PCT`. Arm angles are in `line-controller.ino` (`ANGLE_*`); send
`{"action":"angle","deg":N}` to `factory/sorter1/line/cmd` to test one.

## Troubleshooting

- UNO `mqtt not connected, error -2`: UNO and Pi are on different networks. Same hotspot, `MQTT_HOST` = `hostname -I`.
- Every item goes to unknown with 0 samples: the serial bridge is not running (or the Serial Monitor holds the port).
- Nano reconnects over and over (USB error -71): try another cable and port; flash with the double-tap reset.
- Twin badge "disconnected": the 9001 listener is missing on the Pi (`ss -ltn | grep 9001`).
- Security note: the broker is open (no passwords, no TLS) for development.

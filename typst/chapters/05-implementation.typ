= Implementation <sec:impl>
== Perception: color classification on the Nano <sec:nano>
*Sensor:* Color is measured by the APDS-9960 chip that is soldered on the Arduino Nano 33 BLE Sense. It returns four 16-bit counts per reading: red, green, blue and _clear_ (unfiltered light), accessed through the official `Arduino_APDS9960` library (`APDS.readColor`). The chip has no controlled light source for reflected color, so the readings depend on ambient light, this is the main limitation of the perception layer and is discussed in @sec:results.

*Features:* A raw count mixes two things: the color of the object and how much light reaches the sensor. To separate them, each reading is turned into four features: $x = (r/s, g/s, b/s, ln(1 + c)), quad s = r + g + b$
where $c$ is the clear channel. The first three are _chromaticity shares_, they sum to one and do not change if the whole scene becomes brighter or darker, so they carry the color. The last is the logarithm of the overall brightness, which lets the model learn that a reading is unreliable when the sensor is almost saturated or in the dark.

*Model:* The classifier is a multinomial logistic regression (softmax regression) over three classes (red, green, blue), trained with scikit-learn (`LogisticRegression`, default L2 regularization and L-BFGS solver) after standardizing the features with `StandardScaler`. For class $k$ the model computes a score $z_k = bold(w)_k dot ((x - mu) / sigma) + b_k$ and the output is the softmax $p_k = e^(z_k) / sum_j e^(z_j)$ 
The predicted color is $arg max_k p_k$ and $p_k$ is reported as the _confidence_. This value is a relative score and not a calibrated probability, which is why the gateway never trusts a single reading (@sec:gateway).

We do not use a TinyML runtime such as TensorFlow Lite for Microcontrollers @david2021tflm. The whole model has 23 floating-point constants (12 weights, 3 biases, and the mean and scale of the 4 features), and inference needs roughly twelve multiply-adds, one logarithm and three exponentials. An inference runtime would add flash and RAM overhead and a conversion pipeline without any benefit for a model this small. Instead, `ml/export_c.py` trains the model on the host and writes the constants and a `classify_color()` function to a C header (`color_model.h`), which the sketch includes. The model therefore runs directly on the Nano, in plain C with `math.h`, and no network connection is needed to classify.

*Dataset and evaluation:* Labelled samples were collected with `tools/log_colors.py`, which reads the sensor over USB serial while the operator holds one object in front of it and stores the counts with the label in a CSV file. Repeated readings are discarded because the sensor updates more slowly than it is polled. Consecutive readings are almost identical, so a random train/test split would leak near-copies and overestimate accuracy. We therefore use grouped five-fold cross-validation (`GroupKFold`) with blocks of 20 consecutive samples, and compare a threshold rule (baseline), logistic regression, a depth-four decision tree and an MLP with eight hidden units. The logistic regression was chosen because it matched the others while being the simplest to export and to explain. The results are in @sec:offline.

*Software versions:* On the host, the model is trained with `scikit-learn` 1.9.1 and `numpy` 2.5.5, and the Python services use `paho-mqtt` 2.2.0, `pyserial` 3.5 and `influxdb-client` 1.50.0. The firmware uses `Arduino_APDS9960` 1.0.4, `ArduinoMqttClient` 0.1.8 and `ArduinoJson` 7.4.3, with the Arduino Mbed OS Nano Boards core 4.4.1 and the Arduino UNO R4 Boards core 1.6.0. The infrastructure is Mosquitto 2, InfluxDB 2.7, Grafana 11.2.0 and `mqtt.js` 5.10.1.

*Firmware:* The `color-classifier` sketch polls the sensor, skips readings that did not change and readings with a clear value below a minimum, classifies the rest, and prints one JSON line per reading over USB serial at 115200 baud, for example:
```json
{"device":"nano1","color":"red","confidence":0.93,"model":"logreg",...} 
```
A small host-side bridge (`tools/serial_bridge.py`, using `pyserial` and `paho-mqtt`) validates each line, adds a timestamp and publishes it to `color/classification` with QoS 1. 

== Line controller on the UNO R4 WiFi <sec:uno>
The UNO firmware is written for the Arduino core of the R4 and uses `WiFiS3` (Wi-Fi), `ArduinoMqttClient` (MQTT), `ArduinoJson` v7 (message encoding) and `Servo`. Its loop is non-blocking, so detection, MQTT traffic, telemetry and actuation all progress together.

*Item detection:* The distance sensor is an analog ultrasonic module, read with a 10-bit ADC and converted by $d = V_"out" / V_"in" times 520$ cm, averaged over four samples. At start-up the controller measures the empty belt (32 samples) as a baseline. An item is present when the distance falls more than a fixed margin below that baseline, and it ends only after the distance has stayed normal for a debounce interval, so that one object produces exactly one event. On detection the UNO stops the belt immediately and publishes `line/item`.

*Actuation:* The belt is driven by a continuous-rotation servo, where a command of 90 degrees means stopped and the offset sets speed and direction. The diverter is a positional SG90 servo with one angle per bin. Divert commands are placed in a queue of eight entries with an execution time (`now + delay_ms`); the arm holds the position for a short interval and returns to neutral, and a `line/bin` message with a per-bin counter confirms each action.

*Connectivity:* The UNO publishes telemetry every 500 ms, retries the broker connection every three seconds, and publishes a retained `line/status` on every connection. The connection also registers an MQTT last-will message (retained, QoS 1, on `line/status`, with `belt` set to `offline`) and a 10 s keep-alive, so when the UNO crashes or loses power the broker replaces the retained status after about 15 s, and the twin and the gateway do not keep believing that the belt is running.

== Gateway and sequencing <sec:gateway>
The gateway logic is a Python program (`gateway/sorter.py`) running on the Raspberry Pi. It implements the state machine of @sec:sequencing in a `Sequencer` class that is independent of the network: it receives messages and a clock, and calls a publish function. This separation allows the logic to be tested without hardware: twelve unit tests (`gateway/test_sorter.py`) use a fake clock and a fake publisher to cover the normal cycle, the vote outcomes, both timeouts, busy and stale messages, malformed JSON and the start-up case.

*Decision rule:* Every reading is a pair (color, confidence). The gateway sums the confidence per color and selects the color with the largest total. The decision confidence is that total divided by the _number of readings_, so disagreement between readings lowers it even when each individual reading was confident. If the winner is not one of the three bins, or the decision confidence is below 0.6, the item is sent to the reject bin. This turns a noisy single-shot classifier into a more reliable system decision. The main parameters are three readings per decision (`MIN_SAMPLES`), a 2 s timeout, a confidence threshold of 0.6, a belt speed of 10% and 2 s of belt run time from the sensor to the arm (`TRAVEL_DELAY_MS`); all are constants at the top of `gateway/sorter.py`.

== Cloud <sec:cloud>
The cloud layer runs on the laptop as Docker containers (InfluxDB 2.7, Grafana 11.2 and, for development without the Pi, a Mosquitto broker). On the real line the broker is the one on the Pi and the cloud only _subscribes_ to it, so the control loop does not depend on the laptop: if the cloud is switched off, the line keeps sorting and only the history and the dashboard are lost.

*Ingest:* A small Python service (`cloud/ingest/ingest.py`) subscribes to `factory/sorter1/#` as the read-only `monitor` user and writes every message to InfluxDB. A pure function, `to_points(topic, payload)`, maps each topic to one measurement (`ultrasonic`, `item`, `bin`, `status`, `classification`), with the identifying values as tags and the numbers as fields. Malformed messages produce no point and a failed write is only logged, so one bad packet cannot stop the service, and the function is covered by unit tests without a broker or a database. The Nano reports continuously, also while the belt is empty, and storing these readings made the dashboard meaningless (more than a thousand readings of one color against a few dozen real ones in our first test), so the ingest stores classifications only during the few seconds after an item is detected.

*Dashboard:* The Grafana data source and the dashboard are _provisioned_ from files in the repository, so `docker compose up` gives the same dashboard on any machine, with no manual setup. It has six panels, written in the Flux query language (@fig:grafana): items sorted per bin, items detected, belt state over time, ultrasonic distance, classification confidence per color as individual readings, and the number of readings per color.

*Digital twin:* The twin (`twin-ui/index.html`) is a single web page with no server of its own. The browser connects to the Pi's broker over MQTT on WebSockets (port 9001, with the `mqtt.js` library) as the read-only `monitor` user and redraws an SVG scene of the line (@fig:twin, right): the belt animates when the status says _running_, an item appears at the sensor when `line/item` arrives and takes the classified color, the arm turns to the angle reported by the UNO in `line/status`, and the item travels to its bin with a duration derived from the `hold_ms` of the `divert` command, so the animation follows the real timing. Following the classification of Kritzinger et al. @kritzinger2018digital, this is a _digital shadow_: data flows automatically from the physical line to the model, but not in the other direction. Sending commands from the twin to the line was considered, but it would require a validated control path and the security work above first, so it is left as future work.

#figure(
  image("../figures/grafana.png", width: 50%),
  caption: [Grafana dashboard: bin counters, belt state, ultrasonic distance (the dips are items), and the confidence of each reading.],
) <fig:grafana>

#figure(
  grid(
    columns: (38fr, 62fr), column-gutter: 6pt, align: horizon,
    image("../figures/rig.jpg", width: 100%),
    image("../figures/twin.png", width: 100%),
  ),
  caption: [Left: the physical line. Right: its digital twin.],
) <fig:twin>

== Security <sec:security>
The line is a cyber-physical system: a message on `line/cmd` moves a belt and an arm. An MQTT broker that accepts anyone on the network would let any device on the Wi-Fi stop the line, divert items, or poison the data that the twin and the dashboard show. The security work therefore focuses on _who may talk to the broker_ and _what each device may publish or read_.

*Threat model:* We assume an attacker on the same Wi-Fi network as the devices, without physical access to the boards or the Raspberry Pi, and consider four threats: _command spoofing_ (publishing `divert`, `belt` or `estop` on `line/cmd`), _data spoofing_ (fake classifications, items or bin confirmations), _rogue clients_ that subscribe to everything, and _eavesdropping_ on the network traffic.

*Authentication:* Mosquitto runs with `allow_anonymous false` and a password file on both listeners (MQTT on 1883 and WebSockets on 9001 for the twin). Each device has its own user: `gateway`, `uno1`, `nano`, `monitor` and `admin`. The passwords are random 20-character strings generated by `security/setup_broker.sh`, stored hashed by the broker (`mosquitto_passwd`). The Python clients read the password from the `MQTT_PASS` environment variable, and the UNO has it in its `secrets.h`.

*Authorization (least privilege):* A password alone is not enough, because a stolen or leaked credential of one device must not give control of the whole line. An access control list (`security/acl.conf`) restricts every user to the topics that its role needs (@tab:acl). For example, the Nano's user can only publish classifications, so an attacker who extracts its password from the bridge cannot move the arm. The twin and the cloud ingest use the read-only `monitor` user, so a compromised web page or dashboard cannot send commands. The UNO needs write access to `line/status` because its MQTT last-will message, which marks it offline, is published by the broker on its behalf.

#figure(
  {
    set text(size: 8pt)
    set par(first-line-indent: 0em)
    table(
      columns: (auto, 1fr, 1fr), align: (left, left, left), stroke: 0.4pt,
      [*User*], [*Publish*], [*Subscribe*],
      [`gateway`], [`line/cmd`], [`line/item`, `line/bin`, `line/status`, `color/classification`],
      [`uno1`], [`line/item`, `line/bin`, `line/status`, `line/ultrasonic`], [`line/cmd`],
      [`nano`], [`color/classification`], [`line/item`],
      [`monitor`], [none], [`factory/#`],
      [`admin`], [`factory/#`], [`factory/#`],
    )
  },
  caption: [Topic permissions per user (under `factory/sorter1/`).],
) <tab:acl>

*Verification.* We tested the broker with `mosquitto_pub` and `mosquitto_sub` on the Pi, using a harmless message so that the line did not move. (a) A client without credentials, and one with a wrong password, are both refused (`Connection Refused: not authorised`, exit code 5). (b) The `monitor` user, which the twin and the ingest service use, receives the data of the line. When it publishes to `line/cmd`, the broker acknowledges the message (PUBACK, return code 0) but does not deliver it: a subscriber on that topic received the message sent by `admin` and not the one sent by `monitor`. (c) The `nano` user can subscribe to `line/cmd` (SUBACK with granted QoS 0) but receives nothing, while the same message sent by `admin` reached another subscriber. Mosquitto therefore enforces the ACL silently, without an error to the client, so we checked the delivery of the messages and not only the acknowledgements.

*What is not implemented:* Traffic is not encrypted: MQTT 3.1.1 sends the user name and password in clear text in the CONNECT packet @mqtt311, so an attacker who can sniff the Wi-Fi can read them and replay them. TLS on the broker (port 8883 and `wss` for the twin) is the next step and would address threat (4); we did not add it because certificate handling on a microcontroller and on a browser served from an arbitrary hotspot address was a larger risk to the working line than the remaining time allowed. Instead, the demo runs on a private hotspot with a WPA2 password, which keeps outsiders away from the broker but does not protect against someone who has joined that network. Other known limits: the twin receives its password in the page address, the `admin` credentials exist on the Pi, passwords are not rotated, and the USB link between the Nano and the bridge is trusted because it needs physical access.

= Solution Architecture <sec:arch>
== Components and interactions <sec:components>
The system follows the four-layer IoT model and is organized as shown in @fig:arch. Two microcontrollers form the perception layer. The *Arduino Nano 33 BLE Sense* carries the on-board APDS-9960 color sensor and runs the TinyML classifier. The *Arduino UNO R4 WiFi* owns the physical line: an analog ultrasonic distance sensor detects items, a continuous-rotation servo drives the belt, and an SG90 servo moves the diverter arm. A *Raspberry Pi* acts as the gateway; it hosts the MQTT broker and the sequencing logic. A cloud layer, simulated on a laptop with Docker, stores the data (InfluxDB) and plots it (Grafana), and a web page mirrors the line as a digital twin.

#figure(
  {
    set text(size: 8pt)
    set par(first-line-indent: 0em)
    let box-cell(body, fill: luma(240)) = rect(width: 100%, inset: 5pt, radius: 2pt, fill: fill, align(center, body))
    grid(
      columns: (1fr, 1fr), row-gutter: 3pt, column-gutter: 6pt,
      grid.cell(colspan: 2, text(weight: "bold")[Application layer]),
      box-cell[Grafana dashboard], box-cell[2D digital twin (web)],
      grid.cell(colspan: 2, align(center)[↕ MQTT (twin, WebSockets) / queries]),
      grid.cell(colspan: 2, text(weight: "bold")[Cloud (laptop, Docker)]),
      box-cell[InfluxDB], box-cell[Ingest service],
      grid.cell(colspan: 2, align(center)[↕ MQTT]),
      grid.cell(colspan: 2, text(weight: "bold")[Gateway (Raspberry Pi)]),
      box-cell[Mosquitto broker], box-cell[Sequencer (`sorter.py`)],
      grid.cell(colspan: 2, align(center)[↕ Wi-Fi (MQTT) #h(2em) ↕ USB serial bridge (Nano)]),
      grid.cell(colspan: 2, text(weight: "bold")[Perception layer]),
      box-cell[UNO R4 WiFi: ultrasonic, belt, diverter], box-cell[Nano 33 BLE Sense: color + TinyML],
    )
  },
  caption: [Layered architecture. All components exchange JSON messages through the MQTT broker.],
) <fig:arch>

The central design choice is a *single message bus*. No device talks to another directly: the Nano never commands the UNO, and the UNO never reads the Nano. Everything goes through broker topics, and the gateway is the only component that decides. This keeps the devices simple, makes every interaction observable and lets the twin and the dashboard be added without touching the firmware.

== Stop-and-read sequencing <sec:sequencing>
The color sensor has no light source of its own and its readings are noisy, so the belt does not carry items past it at speed. Instead, the line uses a _stop-and-read_ cycle, coordinated by the gateway:
+ the UNO detects an item (ultrasonic distance drops below the empty-belt baseline), stops the belt locally and publishes to `line/item`;
+ the Nano classifies the color repeatedly and publishes each result on `color/classification`;
+ the gateway collects at least three readings, or whatever arrived within two seconds, and computes a confidence-weighted vote. Disagreement or low confidence sends the item to the reject bin;
+ the gateway sends `divert` with the chosen bin; the arm moves first, while the belt is still stopped, because there is little room between the sensor and the arm;
+ the UNO confirms that the arm is in position with `line/bin`; the gateway then restarts the belt, and the arm holds its position until the item has passed.

The UNO stops the belt on its own, without waiting for the gateway, so that the item cannot travel past the sensor because of network latency. The gateway repeats the stop command as a backup. The sequencer is a small state machine with four states (_idle_, _collecting_, _diverting_, _releasing_) and a timeout on each waiting state, so a lost message cannot block the line. Items detected while the machine is busy are ignored, and a confirmation for another item does not release the current one.

== Protocol and message format <sec:protocol>
Devices communicate over MQTT @mqtt311 using the topic root `factory/sorter1/`. MQTT was chosen over HTTP and CoAP because publish/subscribe decouples producers from consumers: the twin, the dashboard and the sequencer can all listen to the same stream, and a new consumer needs no change on the devices. @tab:topics lists the topics. Payloads are compact JSON objects with a device identifier and a per-device sequence number (`seq`) used to detect lost messages.

#figure(
  {
    set text(size: 8pt)
    set par(first-line-indent: 0em)
    table(
      columns: (auto, auto, 1fr), align: (left, center, left), stroke: 0.4pt,
      [*Topic* (under `factory/sorter1/`)], [*From*], [*Payload*],
      [`line/ultrasonic`], [UNO], [`distance_cm`],
      [`line/item`], [UNO], [`item_id`, `event`],
      [`line/bin`], [UNO], [`item_id`, `bin`, `count`],
      [`line/status`], [UNO], [`belt`, `speed_pct`, `diverter_deg` (retained)],
      [`color/classification`], [Nano], [`color`, `confidence`, `model`],
      [`line/cmd`], [gateway], [`divert`, `belt`, `estop`],
    )
  },
  caption: [MQTT topics and their payloads.],
) <tab:topics>

An example of a classification and the matching command:

```json
{"device":"nano1","color":"red","confidence":0.93,"model":"logreg"}
{"action":"divert","item_id":7,"bin":"red","delay_ms":0,"hold_ms":4000}
```
#linebreak()
Reliability follows the importance of each message. Commands and classifications use QoS 1, so they are acknowledged and not silently lost. High-rate telemetry such as the distance stream uses QoS 0. The line status is _retained_: a gateway that starts after the UNO, or restarts, immediately receives the last known belt state and can recover, which removed a start-up race we found during testing. The UNO ignores unknown actions and malformed commands.

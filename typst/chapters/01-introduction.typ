= Introduction <sec:intro>
Manufacturing is moving towards connected, data-driven production, a trend often called Industry 4.0 @xu2018industry. In this setting, sensors and actuators on the shop floor exchange data with gateways and cloud platforms, and a _digital twin_, a live virtual replica of the physical system, lets operators observe and reason about the line without standing next to it @grieves2017digital. Sorting items by a visual property is one of the simplest tasks of this kind: it needs sensing, a decision, an actuation, and a feedback loop, which makes it a good small-scale model of a smart factory.

This project presents a miniature conveyor-belt sorter that separates objects into bins by color, together with its digital twin. The decision is not taken by a central server alone. A TinyML classifier runs directly on a microcontroller next to the color sensor @warden2019tinyml, a second microcontroller controls the belt and
the diverter arm, a Raspberry Pi gateway sequences the process, and a cloud layer stores the data and shows it on a dashboard, while a web page mirrors the line as a two-dimensional twin. All devices communicate through MQTT @mqtt311.

The main contributions are:
- an end-to-end IoT architecture that covers the perception, communication, processing and application layers on low-cost hardware (Arduino Nano 33 BLE Sense, Arduino UNO R4 WiFi, Raspberry Pi);
- a color classifier trained on our own dataset and deployed as a plain C function on the microcontroller, evaluated with a leakage-free cross-validation scheme;
- a stop-and-read sequencing strategy in which the gateway combines several classifications into one decision, trading a little throughput for reliability;
- a live digital twin and dashboard fed by the same MQTT stream, and a first security hardening of the message bus.

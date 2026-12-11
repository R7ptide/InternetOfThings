#import "lncs.typ": lncs

#show: lncs.with(
  title: [IoT Smart Factory: A Color-Sorting Conveyor Belt with a Digital Twin],
  authors: (
    (
      name: "Salvador Barreto",
      institute: "MIA+MCS 2026/2027",
      address: "Universidade do Minho, Braga, Portugal",
      email: "pg59798@uminho.pt",
    ),
  ),
  abstract: [
    A miniature smart factory in which a conveyor belt sorts red, green and blue items into bins. An Arduino Nano 33 BLE Sense classifies the color with a logistic regression model that runs on the microcontroller, an Arduino UNO R4 WiFi controls the belt, the diverter arm and the item detection, and a Raspberry Pi runs the MQTT broker and the gateway, which decides by a confidence-weighted vote over several readings and rejects uncertain items. A cloud layer stores the data in InfluxDB and shows it in Grafana, and a web page acts as a 2D digital twin that mirrors the line in real time. 
  ],
  keywords: ("Internet of Things", "TinyML", "Digital Twin", "MQTT", "Smart Factory"),
)

#include "chapters/01-introduction.typ"
#include "chapters/02-contextualization.typ"
#include "chapters/03-related-work.typ"
#include "chapters/04-architecture.typ"
#include "chapters/05-implementation.typ"
#include "chapters/06-results.typ"
#include "chapters/07-conclusions.typ"

#bibliography("refs.bib", title: "References", style: "springer-mathphys")

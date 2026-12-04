import argparse
import itertools
import json
import os
import random
import threading

import paho.mqtt.client as mqtt

ROOT = "factory/sorter1"
COLORS = ["red", "green", "blue"]


def main():
    parser = argparse.ArgumentParser(description="Stands in for the Nano: answers every detected item with color readings.")
    parser.add_argument("--color", choices=COLORS, help="always report this color (default: cycle red, green, blue)")
    parser.add_argument("--error-rate", type=float, default=0.0, help="chance that one reading is wrong (0 to 1)")
    parser.add_argument("--readings", type=int, default=4)
    parser.add_argument("--host", default=os.environ.get("MQTT_HOST", "localhost"))
    parser.add_argument("--mqtt-port", type=int, default=int(os.environ.get("MQTT_PORT", "1883")))
    args = parser.parse_args()

    cycle = itertools.cycle(COLORS)
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    if os.environ.get("MQTT_PASS"):
        client.username_pw_set(os.environ.get("MQTT_USER", "nano"), os.environ["MQTT_PASS"])

    def on_connect(client, userdata, flags, reason_code, properties):
        print("connected to broker:", reason_code)
        client.subscribe(f"{ROOT}/line/item", qos=1)

    def send_readings(true_color):
        stop = threading.Event()
        for _ in range(args.readings):
            stop.wait(0.25)
            color = true_color
            if random.random() < args.error_rate:
                color = random.choice([c for c in COLORS if c != true_color])
            payload = {"device": "nano1", "color": color, "confidence": round(random.uniform(0.8, 0.99), 2),
                       "model": "fake"}
            client.publish(f"{ROOT}/color/classification", json.dumps(payload), qos=1)
        print(f"  sent {args.readings} readings for {true_color}")

    def on_message(client, userdata, msg):
        try:
            data = json.loads(msg.payload)
        except ValueError:
            return
        if data.get("event") != "detected":
            return
        color = args.color or next(cycle)
        print(f"item {data.get('item_id')} detected, pretending it is {color}")
        threading.Thread(target=send_readings, args=(color,), daemon=True).start()

    client.on_connect = on_connect
    client.on_message = on_message
    client.connect(args.host, args.mqtt_port)
    try:
        client.loop_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()

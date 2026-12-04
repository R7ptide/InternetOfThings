import json
import os
import threading
import time

ROOT = "factory/sorter1"
ITEM_WINDOW_S = 4.0  # store classifications only this long after an item is detected
BUCKET = os.environ.get("INFLUX_BUCKET", "factory")


def to_points(topic, payload):
    """Turn one MQTT message into a list of points: {measurement, tags, fields}. Bad input gives []."""
    try:
        data = json.loads(payload)
    except (ValueError, TypeError):
        return []
    if not isinstance(data, dict):
        return []
    device = str(data.get("device", "unknown"))

    try:
        if topic.endswith("/line/ultrasonic"):
            return [{"measurement": "ultrasonic", "tags": {"device": device},
                     "fields": {"distance_cm": float(data["distance_cm"])}}]
        if topic.endswith("/line/item"):
            return [{"measurement": "item", "tags": {"device": device, "event": str(data["event"])},
                     "fields": {"item_id": int(data["item_id"])}}]
        if topic.endswith("/line/bin"):
            return [{"measurement": "bin", "tags": {"device": device, "bin": str(data["bin"])},
                     "fields": {"count": int(data["count"]), "item_id": int(data["item_id"])}}]
        if topic.endswith("/line/status"):
            return [{"measurement": "status", "tags": {"device": device},
                     "fields": {"speed_pct": int(data["speed_pct"]),
                                "running": 1 if data["belt"] == "running" else 0,
                                "diverter_deg": int(data["diverter_deg"])}}]
        if topic.endswith("/color/classification"):
            return [{"measurement": "classification",
                     "tags": {"device": device, "color": str(data["color"]), "model": str(data.get("model", "unknown"))},
                     "fields": {"confidence": float(data["confidence"])}}]
    except (KeyError, ValueError, TypeError):
        return []
    return []


def main():
    import paho.mqtt.client as mqtt
    from influxdb_client import InfluxDBClient, Point
    from influxdb_client.client.write_api import SYNCHRONOUS

    broker = os.environ.get("MQTT_HOST", "localhost")
    port = int(os.environ.get("MQTT_PORT", "1883"))
    influx = InfluxDBClient(url=os.environ.get("INFLUX_URL", "http://localhost:8086"),
                            token=os.environ.get("INFLUX_TOKEN", "dev-token-change-me"),
                            org=os.environ.get("INFLUX_ORG", "iot"))
    write = influx.write_api(write_options=SYNCHRONOUS)

    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    if os.environ.get("MQTT_PASS"):
        client.username_pw_set(os.environ.get("MQTT_USER", "monitor"), os.environ["MQTT_PASS"])

    def on_connect(client, userdata, flags, reason_code, properties):
        print("connected to broker:", reason_code)
        client.subscribe(f"{ROOT}/#", qos=1)

    last_item_at = [float("-inf")]

    def on_message(client, userdata, msg):
        if msg.topic.endswith("/line/item"):
            last_item_at[0] = time.monotonic()
        elif msg.topic.endswith("/color/classification") and time.monotonic() - last_item_at[0] > ITEM_WINDOW_S:
            return
        for p in to_points(msg.topic, msg.payload):
            point = Point(p["measurement"])
            for k, v in p["tags"].items():
                point = point.tag(k, v)
            for k, v in p["fields"].items():
                point = point.field(k, v)
            try:
                write.write(bucket=BUCKET, record=point)
            except Exception as exc:  # keep running if InfluxDB is briefly unavailable
                print("influx write failed:", exc)

    client.on_connect = on_connect
    client.on_message = on_message
    client.connect(broker, port)
    client.loop_start()
    print(f"ingest: mqtt {broker}:{port} -> influx bucket {BUCKET}")
    try:
        threading.Event().wait()
    except KeyboardInterrupt:
        pass
    finally:
        client.loop_stop()


if __name__ == "__main__":
    main()

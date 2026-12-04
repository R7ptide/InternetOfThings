import argparse
import csv
import json
import os
import time
from collections import Counter, defaultdict

import paho.mqtt.client as mqtt

ROOT = "factory/sorter1"
FIELDS = ["item_id", "true_color", "predicted_bin", "samples", "readings", "mean_confidence",
          "read_s", "detect_to_bin_s", "wall_time"]


def summarize(path):
    path = os.path.abspath(os.path.normpath(path))
    if not os.path.isfile(path):
        return
    with open(path, mode="r", newline="") as f:
        rows = list(csv.DictReader(f))
    rows = [r for r in rows if r["true_color"]]
    if not rows:
        return
    matrix = defaultdict(Counter)
    for r in rows:
        matrix[r["true_color"]][r["predicted_bin"]] += 1
    cols = ["red", "green", "blue", "unknown"]
    print(f"\n{len(rows)} items in {path}")
    print("true \\ pred   " + "".join(f"{c:>9}" for c in cols))
    for true in ("red", "green", "blue"):
        if true in matrix:
            print(f"{true:<13}" + "".join(f"{matrix[true][c]:>9}" for c in cols))
    ok = sum(1 for r in rows if r["true_color"] == r["predicted_bin"])
    rejected = sum(1 for r in rows if r["predicted_bin"] == "unknown")
    lat = sorted(float(r["detect_to_bin_s"]) for r in rows if r["detect_to_bin_s"])
    print(f"correct {ok}/{len(rows)} = {ok / len(rows):.0%}, rejected {rejected}")
    if lat:
        print(f"detection -> arm in position: median {lat[len(lat) // 2]:.2f} s, max {lat[-1]:.2f} s")


def main():
    parser = argparse.ArgumentParser(description="Log one CSV row per sorted item.")
    parser.add_argument("--host", default=os.environ.get("MQTT_HOST", "localhost"))
    parser.add_argument("--mqtt-port", type=int, default=int(os.environ.get("MQTT_PORT", "1883")))
    parser.add_argument("--true-color", default="", help="what is on the belt now (red, green, blue, ...)")
    parser.add_argument("--out", default="items.csv")
    args = parser.parse_args()

    out_path = os.path.abspath(os.path.normpath(args.out))
    if not out_path.endswith(".csv"):
        parser.error("--out must be a .csv file")
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    new_file = not os.path.exists(out_path)
    out = open(out_path, mode="a", newline="")
    writer = csv.DictWriter(out, fieldnames=FIELDS)
    if new_file:
        writer.writeheader()

    current = {}  # state of the item being processed

    def on_connect(client, userdata, flags, reason_code, properties):
        print("connected to broker:", reason_code)
        client.subscribe(f"{ROOT}/#", qos=1)

    def on_message(client, userdata, msg):
        try:
            data = json.loads(msg.payload)
        except ValueError:
            return
        if not isinstance(data, dict):
            return
        now = time.monotonic()
        topic = msg.topic
        if topic.endswith("/line/item") and data.get("event") == "detected":
            current.clear()
            current.update(item_id=data.get("item_id"), t0=now, readings=[], t_divert=None)
        elif topic.endswith("/color/classification") and current and current.get("t_divert") is None:
            try:
                current["readings"].append((data["color"], float(data["confidence"])))
            except (KeyError, ValueError, TypeError):
                pass
        elif topic.endswith("/line/cmd") and data.get("action") == "divert" and current:
            if data.get("item_id") == current["item_id"]:
                current["t_divert"] = now
        elif topic.endswith("/line/bin") and current and data.get("item_id") == current["item_id"]:
            readings = current["readings"]
            mean_conf = sum(c for _, c in readings) / len(readings) if readings else 0.0
            row = {
                "item_id": current["item_id"],
                "true_color": args.true_color,
                "predicted_bin": data.get("bin"),
                "samples": len(readings),
                "readings": " ".join(f"{c}:{p:.2f}" for c, p in readings),
                "mean_confidence": f"{mean_conf:.2f}",
                "read_s": f"{current['t_divert'] - current['t0']:.2f}" if current["t_divert"] else "",
                "detect_to_bin_s": f"{now - current['t0']:.2f}",
                "wall_time": time.strftime("%Y-%m-%d %H:%M:%S"),
            }
            writer.writerow(row)
            out.flush()
            print(f"item {row['item_id']}: true {args.true_color or '?'} -> {row['predicted_bin']} "
                  f"({row['samples']} samples, {row['detect_to_bin_s']} s)")
            current.clear()

    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    if os.environ.get("MQTT_PASS"):
        client.username_pw_set(os.environ.get("MQTT_USER", "monitor"), os.environ["MQTT_PASS"])
    client.on_connect = on_connect
    client.on_message = on_message
    client.connect(args.host, args.mqtt_port)
    try:
        client.loop_forever()
    except KeyboardInterrupt:
        pass
    finally:
        out.close()
        summarize(out_path)


if __name__ == "__main__":
    main()

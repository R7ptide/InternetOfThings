import json
import os
import threading
import time
from collections import defaultdict

ROOT = "factory/sorter1"

MIN_CONFIDENCE = 0.6      # below this the item goes to the reject bin
BINS = ("red", "green", "blue")
MIN_SAMPLES = 3           # classifications to collect before deciding
COLOR_TIMEOUT_S = 2.0     # decide with whatever we have after this long (none -> unknown)
BELT_SPEED_PCT = 10
TRAVEL_DELAY_MS = 2000     # color sensor -> diverter arm
ARM_HOLD_MARGIN_MS = 2000  # the arm stays in position this long after the item should have passed
ARM_TIMEOUT_S = 3.0       # wait this long for the arm to confirm it is in position
TICK_S = 0.05             # how often timeouts are checked

# DIVERTING: arm is moving, belt still stopped. RELEASING: belt runs, the item travels to the bin.
IDLE, COLLECTING, DIVERTING, RELEASING = "idle", "collecting", "diverting", "releasing"


class Sequencer:
    def __init__(self, publish, clock=time.monotonic, log=print):
        self.publish = publish  # publish(topic, dict)
        self.clock = clock
        self.log = log
        self.lock = threading.Lock()
        self.state = IDLE
        self.item_id = None
        self.samples = []
        self.deadline = 0.0

    # --- helpers -------------------------------------------------------------------------
    def _cmd(self, payload):
        self.publish(f"{ROOT}/line/cmd", payload)

    def start_belt(self):
        self._cmd({"action": "belt", "state": "run", "speed_pct": BELT_SPEED_PCT})

    def _set(self, state, timeout=None):
        self.state = state
        self.deadline = self.clock() + timeout if timeout is not None else 0.0

    def decide(self):
        """Confidence-weighted vote over the collected samples -> (bin, confidence)."""
        if not self.samples:
            return "unknown", 0.0
        votes = defaultdict(float)
        for color, confidence in self.samples:
            votes[color] += confidence
        winner = max(votes, key=votes.get)
        confidence = votes[winner] / len(self.samples)  # disagreement lowers it
        if winner not in BINS or confidence < MIN_CONFIDENCE:
            return "unknown", confidence
        return winner, confidence

    def _finish_reading(self):
        bin_name, confidence = self.decide()
        self.log(f"item {self.item_id}: {len(self.samples)} samples -> {bin_name} ({confidence:.2f})")
        # arm first, belt later: there is little room between the sensor and the arm
        self._cmd({"action": "divert", "item_id": self.item_id, "bin": bin_name, "delay_ms": 0,
                   "hold_ms": TRAVEL_DELAY_MS + ARM_HOLD_MARGIN_MS})
        self._set(DIVERTING, ARM_TIMEOUT_S)

    # --- inputs ----------------------------------------------------------------------------
    def on_message(self, topic, payload):
        try:
            data = json.loads(payload)
        except ValueError:
            self.log(f"ignoring bad JSON on {topic}")
            return
        with self.lock:
            if topic.endswith("/line/item"):
                self._on_item(data)
            elif topic.endswith("/color/classification"):
                self._on_color(data)
            elif topic.endswith("/line/bin"):
                self._on_bin(data)
            elif topic.endswith("/line/status"):
                self._on_status(data)

    def _on_status(self, data):
        # The UNO publishes a retained status on (re)connect. If the belt is stopped and nothing is being
        # processed, start it. This also covers the gateway starting after the UNO, and a UNO reboot.
        if data.get("belt") == "stopped" and self.state == IDLE:
            self.log("belt is stopped and the line is idle, starting it")
            self.start_belt()

    def _on_item(self, data):
        if data.get("event") != "detected":
            return
        if self.state != IDLE:
            self.log(f"item {data.get('item_id')} detected while busy ({self.state}), ignored")
            return
        self.item_id = data.get("item_id")
        self.samples = []
        self._cmd({"action": "belt", "state": "stop"})  # the UNO already stops locally; this is a backup
        self._set(COLLECTING, COLOR_TIMEOUT_S)
        self.log(f"item {self.item_id} detected, reading color")

    def _on_color(self, data):
        if self.state != COLLECTING:
            return  # stale reading, nothing is waiting for it
        try:
            self.samples.append((data["color"], float(data["confidence"])))
        except (KeyError, ValueError, TypeError):
            return
        if len(self.samples) >= MIN_SAMPLES:
            self._finish_reading()

    def _on_bin(self, data):
        if self.state == DIVERTING and data.get("item_id") == self.item_id:
            self.log(f"item {self.item_id}: arm in position for {data.get('bin')} (count {data.get('count')}), starting belt")
            self.start_belt()
            self._set(RELEASING, TRAVEL_DELAY_MS / 1000)

    def tick(self):
        """Call regularly: handles timeouts."""
        with self.lock:
            if not self.deadline or self.clock() < self.deadline:
                return
            if self.state == COLLECTING:
                self.log(f"item {self.item_id}: color timeout")
                self._finish_reading()
            elif self.state == DIVERTING:
                self.log(f"item {self.item_id}: arm did not confirm, giving up")
                self.start_belt()
                self._set(IDLE)
            elif self.state == RELEASING:
                self.log(f"item {self.item_id}: done")
                self._set(IDLE)


def main():
    import paho.mqtt.client as mqtt

    broker = os.environ.get("MQTT_HOST", "localhost")
    port = int(os.environ.get("MQTT_PORT", "1883"))

    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    if os.environ.get("MQTT_PASS"):  # broker with passwords: MQTT_PASS=... (user defaults to this role)
        client.username_pw_set(os.environ.get("MQTT_USER", "gateway"), os.environ["MQTT_PASS"])

    def publish(topic, payload):
        client.publish(topic, json.dumps(payload), qos=1)

    sequencer = Sequencer(publish)

    def on_connect(client, userdata, flags, reason_code, properties):
        print("connected to broker:", reason_code)
        for topic in ("line/item", "color/classification", "line/bin", "line/status"):
            client.subscribe(f"{ROOT}/{topic}", qos=1)

    client.on_connect = on_connect
    client.on_message = lambda c, u, msg: sequencer.on_message(msg.topic, msg.payload)
    client.connect(broker, port)
    client.loop_start()

    stop = threading.Event()
    try:
        while not stop.wait(TICK_S):  # paces the loop; stop.set() would end it
            sequencer.tick()
    except KeyboardInterrupt:
        pass
    finally:
        client.loop_stop()


if __name__ == "__main__":
    main()

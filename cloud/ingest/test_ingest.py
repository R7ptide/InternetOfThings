import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ingest  # noqa: E402

ROOT = ingest.ROOT


def pts(suffix, **payload):
    return ingest.to_points(f"{ROOT}/{suffix}", json.dumps(payload))


def test_ultrasonic():
    p = pts("line/ultrasonic", device="uno1", distance_cm=14.2)
    assert p == [{"measurement": "ultrasonic", "tags": {"device": "uno1"}, "fields": {"distance_cm": 14.2}}]


def test_bin_and_item():
    b = pts("line/bin", device="uno1", item_id=7, bin="red", count=3)[0]
    assert b["tags"]["bin"] == "red" and b["fields"] == {"count": 3, "item_id": 7}
    i = pts("line/item", device="uno1", item_id=7, event="detected")[0]
    assert i["measurement"] == "item" and i["tags"]["event"] == "detected"


def test_status_running_flag():
    on = pts("line/status", device="uno1", belt="running", speed_pct=30, diverter_deg=90)[0]
    off = pts("line/status", device="uno1", belt="stopped", speed_pct=0, diverter_deg=90)[0]
    assert on["fields"]["running"] == 1 and off["fields"]["running"] == 0


def test_classification():
    p = pts("color/classification", device="nano1", color="green", confidence=0.91, model="logreg")[0]
    assert p["tags"]["color"] == "green" and p["fields"]["confidence"] == 0.91


def test_bad_input_is_ignored():
    assert ingest.to_points(f"{ROOT}/line/bin", "not json") == []
    assert pts("line/bin", device="uno1") == []  # missing fields
    assert pts("twin/state", x=1) == []  # topic we do not store
    assert ingest.to_points(f"{ROOT}/line/bin", "[1, 2]") == []


if __name__ == "__main__":
    tests = [(n, fn) for n, fn in sorted(globals().items()) if n.startswith("test_")]
    for name, fn in tests:
        fn()
        print("ok  ", name)
    print(f"{len(tests)} tests passed")

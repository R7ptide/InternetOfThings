# Raspberry Pi gateway setup

The Pi runs the broker, the sequencer and the serial bridge. The UNO and the Nano talk to it.

## 1. Flash the SD card (from the Mac)

Raspberry Pi Imager -> Raspberry Pi OS -> Edit settings:
hostname `iotpi`, username/password, Wi-Fi, enable SSH. Boot the Pi, wait ~2 min, then:

    ssh <user>@iotpi.local

If `.local` does not resolve, use the Pi's IP from the router or hotspot device list.
The Pi and the UNO must be on the same network.

## 2. Install

    sudo apt update && sudo apt install -y python3-venv mosquitto mosquitto-clients rsync
    sudo usermod -aG dialout $USER   # log out and back in afterwards

## 3. Broker reachable from the LAN

Mosquitto 2 only listens locally by default:

    printf "listener 1883\nallow_anonymous true\n\nlistener 9001\nprotocol websockets\nallow_anonymous true\n" | sudo tee /etc/mosquitto/conf.d/lan.conf
    sudo systemctl restart mosquitto

Port 9001 is for the twin web page (WebSockets).

## 4. Copy the code

    git clone https://github.com/R7ptide/InternetOfThings.git

## 5. Python environment (on the Pi)

    cd ~/IoT
    python3 -m venv .venv && source .venv/bin/activate
    pip install -r gateway/requirements.txt -r tools/requirements.txt

## 6. Point the UNO at the Pi

In `firmware/line-controller/secrets.h` set `MQTT_HOST` to the Pi's IP (`hostname -I`) and reflash the UNO.

## 7. Run

    python gateway/sorter.py
    python tools/serial_bridge.py --port /dev/ttyACM0

import os
import traceback
from flask import Flask, jsonify
import requests
from waitress import serve

QBIT_URL = os.environ.get("QBIT_URL", "http://truenas.home.arpa:8085")
QBIT_USERNAME = os.environ["QBIT_USERNAME"]
QBIT_PASSWORD = os.environ["QBIT_PASSWORD"]

app = Flask(__name__)


def format_bytes(byte_count, speed=False):
    if not isinstance(byte_count, (int, float)) or byte_count < 0:
        return "0 B"
    power = 1024
    n = 0
    power_labels = {0: "B", 1: "KB", 2: "MB", 3: "GB", 4: "TB"}
    while byte_count >= power and n < len(power_labels) - 1:
        byte_count /= power
        n += 1
    unit = power_labels[n]
    if speed:
        unit += "/s"
    return f"{byte_count:.2f} {unit}"


@app.route("/qb-stats")
def get_unified_stats():
    try:
        with requests.Session() as session:
            login_res = session.post(
                f"{QBIT_URL}/api/v2/auth/login",
                data={"username": QBIT_USERNAME, "password": QBIT_PASSWORD},
                timeout=5,
            )
            login_res.raise_for_status()
            if "Fails." in login_res.text:
                raise RuntimeError("Login to qBittorrent failed. Check credentials.")

            global_data = session.get(f"{QBIT_URL}/api/v2/transfer/info", timeout=5).json()
            active_torrents_data = session.get(
                f"{QBIT_URL}/api/v2/torrents/info?filter=active", timeout=5
            ).json()

            formatted_torrents = [
                {
                    "name": torrent.get("name", "N/A"),
                    "progress_str": f"{torrent.get('progress', 0) * 100:.1f}%",
                    "progress_raw": torrent.get("progress", 0),
                    "state": torrent.get("state", "N/A").capitalize(),
                    "dl_speed_str": format_bytes(torrent.get("dlspeed"), speed=True),
                    "up_speed_str": format_bytes(torrent.get("upspeed"), speed=True),
                }
                for torrent in active_torrents_data
            ]

            return jsonify(
                {
                    "dl_speed_str": format_bytes(
                        global_data.get("dl_info_speed"), speed=True
                    ),
                    "up_speed_str": format_bytes(
                        global_data.get("up_info_speed"), speed=True
                    ),
                    "dl_data_str": format_bytes(global_data.get("dl_info_data")),
                    "up_data_str": format_bytes(global_data.get("up_info_data")),
                    "active_torrents": formatted_torrents,
                }
            )
    except Exception as exc:
        return jsonify({"error": str(exc), "traceback": traceback.format_exc()}), 500


if __name__ == "__main__":
    serve(app, host="127.0.0.1", port=5002)

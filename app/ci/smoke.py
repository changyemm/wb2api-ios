"""Exercise the exported gateway API with an empty account pool on an isolated CI runner."""
import ctypes
import http.client
import json
import os
from pathlib import Path
import sys
import tempfile


def fetch(path, key=None, payload=None):
    connection = http.client.HTTPConnection("127.0.0.1", 7863, timeout=8)
    headers = {"Authorization": f"Bearer {key}"} if key else {}
    try:
        if payload is None:
            connection.request("GET", path, headers=headers)
        else:
            headers["Content-Type"] = "application/json"
            connection.request("POST", path, json.dumps(payload), headers)
        response = connection.getresponse()
        return response.status, response.read()
    finally:
        connection.close()


def smoke(library_path):
    library = ctypes.CDLL(library_path)
    library.WBStart.argtypes = [ctypes.c_char_p]
    library.WBFree.argtypes = [ctypes.c_void_p]
    library.WBFree.restype = None

    def read_export(getter):
        getter.restype = ctypes.c_void_p
        pointer = getter()
        assert pointer
        try:
            return ctypes.string_at(pointer).decode()
        finally:
            library.WBFree(pointer)

    with tempfile.TemporaryDirectory() as directory:
        assert library.WBStart(os.fsencode(directory)) == 0
        try:
            assert library.WBStart(os.fsencode(directory)) == 1
            state = json.loads(read_export(library.WBJSON))
            assert state["running"] and state["listen"] == "0.0.0.0:7863"
            key = read_export(library.WBAPIKey)
            assert key and key == (Path(directory) / "api_key.txt").read_text().strip()
            # An empty pool legitimately returns 503. Its identity must still match.
            code, data = fetch("/healthz")
            assert code in (200, 503) and json.loads(data)["service"] == "workbuddy2api"
            assert fetch("/panel/")[0] == 200
            for endpoint in ("/status", "/panel/api/overview"):
                assert fetch(endpoint)[0] == 401
                assert fetch(endpoint, key + "-invalid")[0] == 401
                assert fetch(endpoint, key)[0] == 200
            assert fetch("/v1/models")[0] == 401
            config = "/panel/api/config"
            path = Path(directory) / "config.json"
            defaults = json.loads(path.read_text())["schedule"]
            switches = ("checkin", "travel", "activity", "web_activity", "growth", "keepalive", "task_sweep")
            assert all(defaults[name + "_enabled"] is False for name in switches)
            assert defaults["balance_refresh_enabled"] and defaults["balance_refresh_minutes"] == 5
            assert defaults["window_probe_enabled"]
            assert fetch(config, key, {"schedule": {"web_activity_enabled": True, "future": 2**55+1}})[0] == 200
            assert fetch(config, key, {"schedule": {"activity_enabled": False, "activity_hours": [0]}})[0] == 200
            saved = path.read_bytes()
            for invalid in ({"balance_refresh_minutes": 4}, {"checkin_hours": [None]},
                            {"growth_enabled": None}, {"task_sweep_minutes": 2**60}):
                assert fetch(config, key, {"schedule": invalid})[0] == 400
                assert path.read_bytes() == saved
            assert library.WBStop() == 0
            # Simulate an older configuration that allowed editing fixed fields.
            legacy = json.loads(saved)
            legacy["schedule"].update(balance_refresh_enabled=False, window_probe_enabled=False)
            del legacy["schedule"]["task_sweep_enabled"]
            path.write_text(json.dumps(legacy))
            assert library.WBStart(os.fsencode(directory)) == 0
            code, body = fetch(config, key)
            assert code == 200
            settings = json.loads(body)
            assert settings["mobile_schedule"] is True
            schedule = settings["config"]["schedule"]
            assert schedule == dict(defaults, web_activity_enabled=True, activity_hours=[0])
            assert json.loads(path.read_text())["schedule"]["future"] == 2**55+1
        finally:
            assert library.WBStop() == 0
        assert not json.loads(read_export(library.WBJSON))["running"]
    print("Gateway, authentication, schedule merge, validation and restart passed.")


if __name__ == "__main__":
    smoke(sys.argv[1])

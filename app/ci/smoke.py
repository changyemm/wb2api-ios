"""Exercise the exported gateway API with an empty account pool on an isolated CI runner."""
import ctypes
import http.client
import json
import os
from pathlib import Path
import sys
import tempfile


def fetch(path, key=None):
    connection = http.client.HTTPConnection("127.0.0.1", 7863, timeout=8)
    headers = {"Authorization": f"Bearer {key}"} if key else {}
    try:
        connection.request("GET", path, headers=headers)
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
        finally:
            assert library.WBStop() == 0
        assert not json.loads(read_export(library.WBJSON))["running"]
    print("Gateway start/stop, key persistence, panel and bearer authentication passed.")


if __name__ == "__main__":
    smoke(sys.argv[1])

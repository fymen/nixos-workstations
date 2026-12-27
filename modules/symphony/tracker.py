"""Rotate only the native Tracker's short-lived read grant. No task dispatch."""
from contextlib import ExitStack
import json
import os
from pathlib import Path
import signal
import socket
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from identity import installation, need


def publish(template, directory, token):
    # An atomic replacement lets upstream WorkflowStore reload on its own.
    key = "    token: $GITHUB_TOKEN\n"
    need(template.count(key) == 1 and token.isascii() and token.isprintable(), "workflow")
    content = template.replace(key, "    token: " + json.dumps(token) + "\n")
    with tempfile.NamedTemporaryFile(mode="w", dir=directory, delete=False) as tmp:
        tmp.write(content)
        tmp.flush()
        os.fchmod(tmp.fileno(), 0o640)
    os.replace(tmp.name, directory / "WORKFLOW.md")


def serve():
    template = Path(os.environ["SYMPHONY_TEMPLATE"]).read_text(encoding="ascii")
    directory = Path(os.environ["RUNTIME_DIRECTORY"])
    previous = ExitStack()
    notified = False
    try:
        while True:
            with ExitStack() as current:
                token = current.enter_context(installation("maintainer"))
                publish(template, directory, token)
                if not notified:
                    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as peer:
                        peer.sendto(b"READY=1", os.environ["NOTIFY_SOCKET"].replace("@", "\0", 1))
                    notified = True
                # A running App Server thread keeps its original tracker settings.
                # Grace period only. Active streams may outlast the silence timeout.
                time.sleep(20 * 60)
                previous.close()
                previous = current.pop_all()
            time.sleep(10 * 60)
    finally:
        previous.close()


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    try:
        serve()
    except Exception as error:
        print("Tracker grant unavailable", type(error).__name__, file=sys.stderr)
        sys.exit(1)

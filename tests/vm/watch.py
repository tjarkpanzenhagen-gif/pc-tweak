"""Follows the Windows VM from the host: prints its log, takes screenshots, ends with the test result."""
import pathlib
import socket
import subprocess
import sys
import time

shared, mon = pathlib.Path("vm/shared"), pathlib.Path("vm/mon")
seen, start = 0, time.time()


def screenshot(name):
    try:
        with socket.socket(socket.AF_UNIX) as s:
            s.settimeout(5)
            s.connect(str(mon / "hmp.sock"))
            time.sleep(0.2)
            s.sendall(f"screendump /mon/{name}.png -f png\n".encode())
            time.sleep(1)
    except OSError as error:
        print("no screenshot:", error)


for tick in range(70 * 6):
    time.sleep(10)
    log, result = shared / "log.txt", shared / "result.txt"
    if log.exists():
        lines = log.read_text("utf-8-sig", "replace").splitlines()
        print(*lines[seen:], sep="\n", end="\n" if lines[seen:] else "", flush=True)
        seen = len(lines)
    if seen or tick % 12 == 0:
        screenshot(f"{int(time.time() - start):05d}")
    if not seen and tick % 12 == 0:
        tail = subprocess.run(["docker", "logs", "--tail", "2", "windows"], capture_output=True, text=True)
        print(f"[{int(time.time() - start)}s]", (tail.stdout + tail.stderr).strip()[-300:], flush=True)
    if not subprocess.run(["docker", "ps", "-q", "-f", "name=windows"], capture_output=True).stdout:
        sys.exit("VM stopped without a result")
    if result.exists():
        text = result.read_text("utf-8-sig", "replace").strip()
        sys.exit(0 if text == "OK" else text)
sys.exit("timeout")

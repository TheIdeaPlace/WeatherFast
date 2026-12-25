"""Temporary: creates one small and one large simulated iPhone, and prints their type and id."""
import json, subprocess, sys

runtimes = [r for r in json.loads(subprocess.check_output(["xcrun", "simctl", "list", "runtimes", "-j"]))["runtimes"]
            if r["isAvailable"] and "iOS" in r["identifier"]]
runtimes.sort(key=lambda r: [int(n) for n in r["version"].split(".")], reverse=True)
for r in runtimes:
    print(r["identifier"], ", ".join(d["name"] for d in r["supportedDeviceTypes"]), file=sys.stderr)

def make(wanted):
    for name in wanted:
        for r in runtimes:
            for d in r["supportedDeviceTypes"]:
                if d["name"] == name:
                    made = subprocess.run(["xcrun", "simctl", "create", "check", d["identifier"], r["identifier"]], capture_output=True, text=True)
                    if made.returncode == 0:
                        return name.replace(" ", "-") + "/" + r["version"], made.stdout.strip()
    return "none", "none"

print(*make(["iPhone SE (3rd generation)", "iPhone 13 mini", "iPhone 12 mini", "iPhone 16e", "iPhone 17e", "iPhone 17"]))
print(*make(["iPhone 18 Pro Max", "iPhone 17 Pro Max", "iPhone 16 Pro Max", "iPhone 16 Plus"]))

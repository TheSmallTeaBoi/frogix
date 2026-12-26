"""What this computer is and how it is doing, as JSON for ThisComputer.qml."""

import json
import os
import re
import shutil
import socket
import subprocess
import time
from pathlib import Path


def read(path):
    try:
        return Path(path).read_text()
    except OSError:
        return ""


def field(text, name):
    m = re.search(rf"^{name}\s*[:=]\s*(.*)$", text, re.M)
    return m.group(1).strip().strip('"') if m else ""


def processor():
    name = field(read("/proc/cpuinfo"), "model name")
    name = re.sub(r"\((R|TM)\)|\bCPU\b|\bProcessor\b|\b\d+-Core\b|@.*|with Radeon.*", "", name)
    return " ".join(name.split())


def graphics():
    found = []
    try:
        out = subprocess.run(["lspci", "-mm"], capture_output=True, text=True, timeout=3).stdout
    except (OSError, subprocess.SubprocessError):
        return ""
    for line in out.splitlines():
        parts = re.findall(r'"([^"]*)"', line)
        if len(parts) >= 3 and re.search("VGA|3D|Display", parts[0]):
            inner = re.findall(r"\[([^\]]+)\]", parts[2])
            name = re.sub(r" Rev\. \w+$", "", inner[-1] if inner else parts[2])
            found.append(name.split(" / ")[0].strip())
    return ", ".join(dict.fromkeys(found))


def storage():
    """The system disk, then the others. Pooled disks count as their pool."""
    mounts, pooled = [], set()
    for line in read("/proc/self/mounts").splitlines():
        source, target, kind = line.split()[:3]
        target = target.encode().decode("unicode_escape")
        if kind == "fuse.mergerfs":
            try:
                branches = os.getxattr(target + "/.mergerfs", "user.mergerfs.branches").decode()
                pooled |= {b.split("=")[0] for b in branches.split(":")}
            except OSError:
                pass
        elif not source.startswith("/dev/") or target.startswith(("/boot", "/efi", "/run/")):
            continue
        mounts.append((source, target, kind))

    disks, seen = [], set()
    try:
        system = os.stat("/nix/store").st_dev
    except OSError:
        system = os.stat("/").st_dev
    for source, target, kind in mounts:
        if source in seen or target in pooled:
            continue
        try:
            total, used, free = shutil.disk_usage(target)
            home = os.stat(target).st_dev == system
        except OSError:
            continue
        seen.add(source)
        if total < 8 << 30:
            continue
        name = "System" if home else os.path.basename(target).replace("_", " ").capitalize()
        disks.append({"name": name, "system": home, "total": total, "free": free})
    disks.sort(key=lambda d: (not d["system"], -d["total"]))
    return disks[:4]


release = read("/etc/os-release")
memory = field(read("/proc/meminfo"), "MemTotal")
print(
    json.dumps(
        {
            "name": socket.gethostname(),
            "system": " ".join(field(release, "PRETTY_NAME").split(" (")[0].split()),
            "processor": processor(),
            "graphics": graphics(),
            "memory": int(memory.split()[0]) * 1024 if memory else 0,
            "disks": storage(),
            "up": int(float(read("/proc/uptime").split()[0] or 0)),
        }
    )
)

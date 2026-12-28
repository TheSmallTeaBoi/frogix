"""Bluetooth pairing and network password prompts, drawn by vitrina.

Registers as BlueZ's default agent and as a NetworkManager secret agent, asks
the shell (vitrina/AskAgent.qml) and waits for the answer. Questions go out over
Quickshell IPC; answers come back on a socket in XDG_RUNTIME_DIR, so that a
typed password is never on a command line.
"""

import json
import os
import subprocess
import sys

from gi.repository import Gio, GLib

CONFIG = os.path.join(GLib.get_user_config_dir(), "vitrina")
SOCKET = os.path.join(GLib.get_user_runtime_dir(), "vitrina-agent.sock")
BT_PATH = "/dev/frogix/vitrina/bluetooth"
NM = "org.freedesktop.NetworkManager"
NM_PATH = "/org/freedesktop/NetworkManager/SecretAgent"

INTERFACES = """
<node>
  <interface name="org.bluez.Agent1">
    <method name="Release"/>
    <method name="RequestPinCode"><arg type="o" direction="in"/><arg type="s" direction="out"/></method>
    <method name="DisplayPinCode"><arg type="o" direction="in"/><arg type="s" direction="in"/></method>
    <method name="RequestPasskey"><arg type="o" direction="in"/><arg type="u" direction="out"/></method>
    <method name="DisplayPasskey">
      <arg type="o" direction="in"/><arg type="u" direction="in"/><arg type="q" direction="in"/>
    </method>
    <method name="RequestConfirmation"><arg type="o" direction="in"/><arg type="u" direction="in"/></method>
    <method name="RequestAuthorization"><arg type="o" direction="in"/></method>
    <method name="AuthorizeService"><arg type="o" direction="in"/><arg type="s" direction="in"/></method>
    <method name="Cancel"/>
  </interface>
  <interface name="org.freedesktop.NetworkManager.SecretAgent">
    <method name="GetSecrets">
      <arg type="a{sa{sv}}" direction="in"/><arg type="o" direction="in"/>
      <arg type="s" direction="in"/><arg type="as" direction="in"/>
      <arg type="u" direction="in"/><arg type="a{sa{sv}}" direction="out"/>
    </method>
    <method name="CancelGetSecrets"><arg type="o" direction="in"/><arg type="s" direction="in"/></method>
    <method name="SaveSecrets"><arg type="a{sa{sv}}" direction="in"/><arg type="o" direction="in"/></method>
    <method name="DeleteSecrets"><arg type="a{sa{sv}}" direction="in"/><arg type="o" direction="in"/></method>
  </interface>
</node>
"""
bluetooth, network = Gio.DBusNodeInfo.new_for_xml(INTERFACES).interfaces

system = Gio.bus_get_sync(Gio.BusType.SYSTEM)
pending = {}  # id -> what to do with the answer


def shell(function, argument):
    command = ["qs", "ipc", "--any-display", "-p", CONFIG, "call", "vitrina", function, argument]
    try:
        done = subprocess.run(command, capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired) as error:
        print(f"vitrina did not answer: {error}", file=sys.stderr)
        return False
    if done.stdout.strip() != "ok":
        print(f"vitrina did not answer: {done.stdout}{done.stderr}", file=sys.stderr)
        return False
    return True


# done(ok, values) is called exactly once
def ask(key, done, **question):
    drop(key)
    pending[key] = done
    if not shell("prompt", json.dumps(dict(question, id=key))):
        pending.pop(key)
        done(False, {})


# the question no longer wants an answer
def drop(key):
    done = pending.pop(key, None)
    if done:
        shell("unprompt", key)
        done(False, {})


def answered(line):
    reply = json.loads(line)
    done = pending.pop(reply["id"], None)
    if done:
        done(reply["ok"], reply.get("values", {}))


def incoming(_service, connection, _source):
    def read(stream, result):
        line, _length = stream.read_line_finish_utf8(result)
        if line:
            answered(line)
            stream.read_line_async(GLib.PRIORITY_DEFAULT, None, read)
        else:
            connection.close()

    stream = Gio.DataInputStream.new(connection.get_input_stream())
    stream.read_line_async(GLib.PRIORITY_DEFAULT, None, read)
    return True


# ---- Bluetooth

shown = set()  # devices with a code on screen, waiting to be typed on them


def device(path, name):
    try:
        reply = system.call_sync(
            "org.bluez", path, "org.freedesktop.DBus.Properties", "Get",
            GLib.Variant("(ss)", ("org.bluez.Device1", name)), None, Gio.DBusCallFlags.NONE, 2000, None,
        )
        return reply.unpack()[0]
    except GLib.Error:
        return None


def trust(path):
    system.call(
        "org.bluez", path, "org.freedesktop.DBus.Properties", "Set",
        GLib.Variant("(ssv)", ("org.bluez.Device1", "Trusted", GLib.Variant("b", True))),
        None, Gio.DBusCallFlags.NONE, -1, None, None,
    )


def rejected(call):
    call.return_dbus_error("org.bluez.Error.Rejected", "Refused")


def pair(call, path, kind, result=lambda values: None, **question):
    def done(ok, values):
        if not ok:
            return rejected(call)
        try:
            value = result(values)
        except ValueError:
            return rejected(call)
        call.return_value(value)

    name = device(path, "Alias") or path.rsplit("/", 1)[-1]
    ask("bluetooth " + path, done, kind=kind, icon="bluetooth", text=name, **question)


def show(path, code):
    key = "bluetooth " + path
    shown.add(path)
    pending[key] = lambda ok, values: shown.discard(path)
    name = device(path, "Alias") or path.rsplit("/", 1)[-1]
    shell("prompt", json.dumps({
        "id": key, "kind": "show", "icon": "bluetooth", "title": "Type this on the device",
        "text": name, "code": code, "no": "Close",
    }))


def passkey(values):
    number = int(values["passkey"])
    if not 0 <= number <= 999999:
        raise ValueError(number)
    return GLib.Variant("(u)", (number,))


def bluez(bus, sender, path, interface, method, parameters, call):
    args = parameters.unpack()
    if method == "RequestConfirmation":
        pair(call, args[0], "confirm", title="Do the numbers match?", code=f"{args[1]:06}", yes="Pair", no="Cancel")
    elif method == "RequestAuthorization":
        pair(call, args[0], "confirm", title="Pair with this device?", yes="Pair", no="Cancel")
    elif method == "AuthorizeService":
        if device(args[0], "Trusted"):
            return call.return_value(None)
        pair(call, args[0], "confirm", lambda values: trust(args[0]),
             title="Let this device connect?", yes="Allow", no="Deny")
    elif method == "RequestPinCode":
        pair(call, args[0], "input", lambda values: GLib.Variant("(s)", (values["pin"],)),
             title="Enter the device's PIN", yes="Pair", no="Cancel",
             fields=[{"key": "pin", "label": "PIN, often 0000 or 1234", "secret": False}])
    elif method == "RequestPasskey":
        pair(call, args[0], "input", passkey, title="Enter the number it shows", yes="Pair", no="Cancel",
             fields=[{"key": "passkey", "label": "Passkey", "secret": False}])
    elif method in ("DisplayPinCode", "DisplayPasskey"):
        show(args[0], args[1] if method == "DisplayPinCode" else f"{args[1]:06}")
        call.return_value(None)
    else:  # Cancel, Release
        for key in [k for k in pending if k.startswith("bluetooth ")]:
            drop(key)
        call.return_value(None)


# a code on screen goes once the device has paired or given up
def changed(_bus, _sender, path, _interface, _signal, parameters):
    _name, values, _gone = parameters.unpack()
    if path in shown and (values.get("Paired") or values.get("Connected") is False):
        drop("bluetooth " + path)


# ---- NetworkManager

ALLOW_INTERACTION = 0x1
REQUEST_NEW = 0x2  # what it had was refused


def wanted(settings, setting, hints):
    if setting == "802-11-wireless-security":
        kind = settings.get(setting, {}).get("key-mgmt")
        if kind == "none":
            return ["wep-key0"]
        if kind == "ieee8021x":
            return ["leap-password"]
        return ["psk"]
    named = [h for h in hints if not h.startswith("x-vpn-message:")]
    if setting == "wireguard":
        return named or ["private-key"]
    return named or ["password"]


LABELS = {
    "psk": "Wi-Fi password", "wep-key0": "Wi-Fi key", "leap-password": "Password", "password": "Password",
    "private-key": "Private key", "private-key-password": "Key passphrase", "cert-pass": "Key passphrase",
    "pin": "PIN",
}


def networkmanager(bus, sender, path, interface, method, parameters, call):
    if method == "GetSecrets":
        settings, connection, setting, hints, flags = parameters.unpack()
        error = NM + ".SecretAgent."
        if not flags & ALLOW_INTERACTION:
            return call.return_dbus_error(error + "NoSecrets", "Not allowed to ask")

        def done(ok, values):
            if not ok:
                return call.return_dbus_error(error + "UserCanceled", "Cancelled")
            if setting == "vpn":
                secrets = {"secrets": GLib.Variant("a{ss}", values)}
            else:
                secrets = {key: GLib.Variant("s", value) for key, value in values.items()}
            call.return_value(GLib.Variant("(a{sa{sv}})", ({setting: secrets},)))

        name = settings.get("connection", {}).get("id", "a network")
        messages = [h.split(":", 1)[1] for h in hints if h.startswith("x-vpn-message:")]
        ask(f"network {connection} {setting}", done, kind="input",
            icon="wifi" if setting.startswith("802-11") else "key",
            title="That password didn't work" if flags & REQUEST_NEW else "Password needed",
            text=messages[0] if messages else name, yes="Connect", no="Cancel",
            fields=[{"key": k, "label": LABELS.get(k, k), "secret": True} for k in wanted(settings, setting, hints)])
        return
    if method == "CancelGetSecrets":
        connection, setting = parameters.unpack()
        drop(f"network {connection} {setting}")
    # NetworkManager stores what it is given; there is nothing to save here
    call.return_value(None)


# ---- registering, again whenever either daemon restarts


def register(name, path, interface, method, signature, arguments, then=None):
    def done(bus, result):
        try:
            bus.call_finish(result)
        except GLib.Error as error:
            print(f"could not register with {name}: {error.message}", file=sys.stderr)
            return
        if then:
            then()

    system.call(name, path, interface, method, GLib.Variant(signature, arguments),
                None, Gio.DBusCallFlags.NONE, -1, None, done)


def with_bluez(*_):
    manager = ("org.bluez", "/org/bluez", "org.bluez.AgentManager1")
    register(*manager, "RegisterAgent", "(os)", (BT_PATH, "KeyboardDisplay"),
             lambda: register(*manager, "RequestDefaultAgent", "(o)", (BT_PATH,)))


def with_networkmanager(*_):
    # 1: VPN plugins may say which secrets they want
    register(NM, "/org/freedesktop/NetworkManager/AgentManager", NM + ".AgentManager",
             "RegisterWithCapabilities", "(su)", ("dev.frogix.vitrina", 1))


if os.path.exists(SOCKET):
    os.unlink(SOCKET)
service = Gio.SocketService()
service.add_address(Gio.UnixSocketAddress.new(SOCKET), Gio.SocketType.STREAM, Gio.SocketProtocol.DEFAULT, None)
service.connect("incoming", incoming)

system.register_object(BT_PATH, bluetooth, bluez, None, None)
system.register_object(NM_PATH, network, networkmanager, None, None)
system.signal_subscribe("org.bluez", "org.freedesktop.DBus.Properties", "PropertiesChanged",
                        None, "org.bluez.Device1", Gio.DBusSignalFlags.NONE, changed)
Gio.bus_watch_name_on_connection(system, "org.bluez", Gio.BusNameWatcherFlags.NONE, with_bluez, None)
Gio.bus_watch_name_on_connection(system, NM, Gio.BusNameWatcherFlags.NONE, with_networkmanager, None)
GLib.MainLoop().run()

"""The portal's app chooser and permission questions, drawn by vitrina.

xdg-desktop-portal decides when to ask and acts on the answer itself. This only
passes the question to the shell (vitrina/AppChooser.qml, AskPermission.qml)
and waits for it to call Answer or Permit back.
"""

import json
import os
import subprocess
import sys

from gi.repository import Gio, GLib

NAME = "org.freedesktop.impl.portal.desktop.vitrina"
PATH = "/org/freedesktop/portal/desktop"
CONFIG = os.path.join(GLib.get_user_config_dir(), "vitrina")

INTERFACES = """
<node>
  <interface name="org.freedesktop.impl.portal.AppChooser">
    <method name="ChooseApplication">
      <arg type="o" direction="in"/><arg type="s" direction="in"/>
      <arg type="s" direction="in"/><arg type="as" direction="in"/>
      <arg type="a{sv}" direction="in"/>
      <arg type="u" direction="out"/><arg type="a{sv}" direction="out"/>
    </method>
    <method name="UpdateChoices">
      <arg type="o" direction="in"/><arg type="as" direction="in"/>
    </method>
  </interface>
  <interface name="org.freedesktop.impl.portal.Access">
    <method name="AccessDialog">
      <arg type="o" direction="in"/><arg type="s" direction="in"/>
      <arg type="s" direction="in"/><arg type="s" direction="in"/>
      <arg type="s" direction="in"/><arg type="s" direction="in"/>
      <arg type="a{sv}" direction="in"/>
      <arg type="u" direction="out"/><arg type="a{sv}" direction="out"/>
    </method>
  </interface>
  <interface name="dev.frogix.Portal">
    <method name="Answer">
      <arg type="s" direction="in"/><arg type="s" direction="in"/>
    </method>
    <method name="Permit">
      <arg type="s" direction="in"/><arg type="b" direction="in"/>
      <arg type="a{ss}" direction="in"/>
    </method>
  </interface>
  <interface name="org.freedesktop.impl.portal.Request">
    <method name="Close"/>
  </interface>
</node>
"""
chooser, access, answers, request = Gio.DBusNodeInfo.new_for_xml(INTERFACES).interfaces

pending = {}  # handle -> the waiting call, its Request object, what was asked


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


# 0 yes, 1 no or cancelled, 2 it could not be asked
def finish(bus, handle, response, results=None):
    waiting = pending.pop(handle, None)
    if waiting is None:
        return
    call, registration, _ask = waiting
    bus.unregister_object(registration)
    call.return_value(GLib.Variant("(ua{sv})", (response, results or {})))


# show is the shell function that asks; "un" + show takes the question back
def put(bus, call, show, ask):
    handle = ask["handle"]
    registration = bus.register_object(handle, request, closed, None, None)
    pending[handle] = (call, registration, dict(ask, show=show))
    if not shell(show, json.dumps(ask)):
        finish(bus, handle, 2)


def closed(bus, sender, path, interface, method, parameters, call):
    call.return_value(None)
    if path in pending:
        shell("un" + pending[path][2]["show"], path)
        finish(bus, path, 2)


def called(bus, sender, path, interface, method, parameters, call):
    if method == "ChooseApplication":
        handle, app, _window, choices, options = parameters.unpack()
        put(bus, call, "choose", {
            "handle": handle,
            "app": app,
            "choices": choices,
            "last": options.get("last_choice", ""),
            "type": options.get("content_type", ""),
            "name": options.get("filename", ""),
            "uri": options.get("uri", ""),
            "token": options.get("activation_token", ""),
        })
        return
    if method == "AccessDialog":
        handle, app, _window, title, subtitle, body, options = parameters.unpack()
        put(bus, call, "permit", {
            "handle": handle,
            "app": app,
            "title": title,
            "subtitle": subtitle,
            "body": body,
            "deny": options.get("deny_label", ""),
            "grant": options.get("grant_label", ""),
            # (id, label, [(value, label)], default); no values means yes/no
            "choices": [
                {"id": i, "label": label, "values": values, "value": default}
                for i, label, values, default in options.get("choices", [])
            ],
        })
        return
    if method == "UpdateChoices":
        handle, choices = parameters.unpack()
        if handle in pending:
            pending[handle][2]["choices"] = choices
            shell("choose", json.dumps(pending[handle][2]))
    elif method == "Answer":
        handle, choice = parameters.unpack()
        results = {}
        if choice and handle in pending:
            results["choice"] = GLib.Variant("s", choice)
            if pending[handle][2]["token"]:
                results["activation_token"] = GLib.Variant("s", pending[handle][2]["token"])
        finish(bus, handle, 0 if choice else 1, results)
    elif method == "Permit":
        handle, granted, choices = parameters.unpack()
        results = {}
        if granted and choices:
            results["choices"] = GLib.Variant("a(ss)", list(choices.items()))
        finish(bus, handle, 0 if granted else 1, results)
    call.return_value(None)


def acquired(bus, _name):
    for interface in (chooser, access, answers):
        bus.register_object(PATH, interface, called, None, None)


loop = GLib.MainLoop()
Gio.bus_own_name(Gio.BusType.SESSION, NAME, Gio.BusNameOwnerFlags.NONE, acquired, None, lambda *_: loop.quit())
loop.run()

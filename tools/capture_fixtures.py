"""Record a router's answers to the app's read functions, with personal data replaced (07, P0.5).

The answers are for the decoder tests and demo mode (02, Demo). It calls every read function 05 puts in the app on a real
router, records each request with the router's answer, replaces personal data with tools/anonymize.py's rules, and
writes Packages/InternetBoxKit/Sources/DemoRouter/Resources/Fixtures/<model>.json, e.g. IB4-00.json.

Run it in pyinternetbox's environment on the home network, with the router's password in IB_PASSWORD (and IB_HOSTNAME if
the router isn't https://internetbox.swisscom.ch):

    cd ../pyinternetbox
    uv run python ../netzli/tools/capture_fixtures.py

It only reads. It leaves out nmc.backup, whose result is secret, and the functions that open an event channel: the demo
simulates events. Functions with arguments are called for each value the router has: each radio (wifi.radio), access
point (wifi.station_stats, sysbus.net_dev_stats) and Ethernet port (lan.ethernet_port, events.log("ETH<n>")); each
Wi-Fi device (events.log); each device with a schedule (scheduler.device_schedule), and one without; each time limit
(mst.config, mst.stats); both DHCP pools; both kinds of LED; each WireGuard client (wireguard.client_status).

Some answers can't be recorded from a router as it usually is. Entries made here for them, from a recorded schedule,
have "source": "hand-written": a device blocked by its schedule right now, and one allowed by an override that lasts,
and the list of all schedules with these two added.

Before writing, it checks that nothing personal is left: the MAC and public IP addresses, IPv6 prefixes, serial numbers,
UUIDs and other IDs, names, e-mail addresses, keys and passwords in the router's answers. If anything is, it writes
<model>.local.json at the top of this repository instead (git ignores it), says where each one is, and fails. The
router's own answers are only kept in memory. It also lists the text it left that may hold a name, such as the names
of things that aren't devices, for the review.

The owner reviews the file before it's committed: it goes into a public repository.
"""

from __future__ import annotations

import argparse
import copy
import datetime
import json
import os
import re
import socket
import sys
from collections import Counter
from pathlib import Path

import gen_feature_catalog as catalog
import internetbox_client
import requests
import urllib3.util.connection
from anonymize import (
    EMAIL,
    IPV4,
    IPV6,
    KEEP_TEXT_KEYS,
    MAC,
    MDNS_HOST,
    MDNS_INSTANCE,
    UUID,
    Anonymizer,
    is_address,
    is_from_router,
    is_public_ipv4,
    is_vpn_client,
    name_pattern,
    parse_ipv6,
    router_names,
)
from internetbox_client.client import InternetBoxClient
from internetbox_client.utils.helpers import HIDDEN, _is_secret

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "Packages/InternetBoxKit/Sources/DemoRouter/Resources/Fixtures"
PYINTERNETBOX = Path(internetbox_client.__file__).resolve().parent.parent

# Like the app: a session of its own, so the web interface's stays (03, Login).
APPLICATION_NAME = "netzli"

LEFT_OUT = {
    "nmc.backup": "its result is secret",
    "events.open_channel": "it opens an event channel",
    "events.poll": "it reads an event channel",
    "events.subscribe": "it changes an event channel",
    "events.unsubscribe": "it changes an event channel",
    "events.device_network": "it opens an event channel",
    "events.ethernet_ports": "it opens an event channel",
}

# Sent with the router's MAC address for each kind of LED (led.py).
LED_TYPES = ("Status", "Wireless")
DHCP_POOLS = ("default", "guest")
SCHEDULE_TYPES = ("WLAN", "ToD")
WEEK = 7 * 24 * 3600


def body(text: object) -> object:
    """An answer's data, or its status: like the MCP server's _body()."""
    if not isinstance(text, str):
        return None
    try:
        answer = json.loads(text)
    except ValueError:
        return None
    if not isinstance(answer, dict):
        return None
    return answer["data"] if answer.get("data") is not None else answer.get("status")


class Recorder:
    """Stands in for the resources' SessionManager: sends each request to the router, and keeps it with the answer."""

    def __init__(self, session: object) -> None:
        self.session = session
        self.calls: list[tuple[dict, object, dict | None]] = []

    def post(self, endpoint: str, data: dict | None = None, auth_required: bool = True, *, timeout: object = None) -> str:
        call = {"verb": "POST", "path": endpoint, "body": json.loads(json.dumps(data)), "auth": auth_required}
        try:
            extra = {} if timeout is None else {"timeout": timeout}
            text = self.session.post(endpoint, data, auth_required, **extra)
        except requests.HTTPError as error:
            self.calls.append((call, None, failure(error.response)))
            raise
        self.calls.append((call, json.loads(text), None))
        return text

    def get(self, endpoint: str | None = None, auth_required: bool = True) -> str:
        raise AssertionError(f"GET {endpoint}: fixtures have no form for plain GET requests")

    def download(self, endpoint: str) -> str:
        raise AssertionError(f"{endpoint}: files aren't recorded")

    def upload(self, endpoint: str, field: str, filename: str, content: bytes) -> str:
        raise AssertionError(f"{endpoint}: reads don't upload")


def failure(response: requests.Response | None) -> dict:
    """An HTTP error answer as fixtures have it: the status and the router's reasons."""
    if response is None:
        return {"http_status": 0, "reasons": []}
    try:
        errors = response.json().get("errors") or []
    except (AttributeError, ValueError):
        errors = []
    reasons = [{key: error[key] for key in ("error", "description", "info") if key in error} for error in errors if isinstance(error, dict)]
    return {"http_status": response.status_code, "reasons": reasons}


class Capture:
    """Calls functions through a Recorder and turns its requests into fixture entries, each call once."""

    def __init__(self, client: InternetBoxClient) -> None:
        self.recorder = Recorder(client._sm)
        self.resources = {name: type(resource)(session_manager=self.recorder) for name, resource in vars(client).items() if name != "_sm"}
        self.entries: list[dict] = []
        self.seen: set[tuple[str, str]] = set()

    def call(self, function: str, **arguments: object) -> object:
        """The function's result, or None if the router refused; its requests become entries."""
        group, method = function.split(".")
        start = len(self.recorder.calls)
        try:
            result = getattr(self.resources[group], method)(**arguments)
        except requests.HTTPError:
            result = None
        except requests.RequestException as error:
            print(f"{function}({arguments}): no answer: {type(error).__name__}")
            result = None
        except (ValueError, KeyError, TypeError, AttributeError) as error:
            # pyinternetbox couldn't use an answer; the requests and answers are still the router's.
            print(f"{function}({arguments}): {type(error).__name__}: {error}")
            result = None
        for call, answer, error in self.recorder.calls[start:]:
            # Sent without the session, a call can get a shorter answer (nmc.wan_status): it's another call.
            key = (call["path"], json.dumps(call["body"], sort_keys=True), call["auth"])
            if key in self.seen:
                continue
            self.seen.add(key)
            entry = {"function": function, "arguments": arguments, "call": call, "answer": answer}
            if error is not None:
                entry["error"] = error
            self.entries.append(entry)
        return result

    def answers(self, path: str, **parameters: object) -> list[dict]:
        """The answers recorded for calls to a path whose body has these parameters, whichever function made them."""
        return [
            entry["answer"]
            for entry in self.entries
            if entry["call"]["path"] == path
            and isinstance(entry["answer"], dict)
            and all((entry["call"]["body"] or {}).get(key) == value for key, value in parameters.items())
        ]


def reads() -> list[dict]:
    """The read functions 05 puts in the app, in its order, except those left out."""
    methods = catalog.introspect()
    catalog.check(methods)
    return [
        method
        for method in methods
        if catalog.MAP[catalog.key(method)][0] != catalog.L and method["action"] == "read" and catalog.key(method) not in LEFT_OUT
    ]


def record(client: InternetBoxClient) -> tuple[Capture, dict]:
    capture = Capture(client)
    info = body(capture.call("devices.info")) or {}

    functions = reads()
    for method in functions:
        if all("default" in parameter for parameter in method["params"]):
            capture.call(catalog.key(method))
    capture.call("nmc.wan_status", details=True)
    for schedule_type in SCHEDULE_TYPES:
        capture.call("scheduler.complete_schedules", schedule_type=schedule_type)
    for pool in DHCP_POOLS:
        capture.call("dhcp.static_leases", pool=pool)
    for kind in LED_TYPES:
        capture.call("led.status", type=kind)

    # The Wi-Fi: the access points and radios in the MIBs wifi.summary read.
    access_points, radios = set(), set()
    for answer in capture.answers("/sysbus/NeMo/Intf/lan:getMIBs") + capture.answers("/sysbus/NeMo/Intf/guest:getMIBs"):
        status = answer.get("status")
        if isinstance(status, dict):
            access_points.update((status.get("wlanvap") or {}).keys())
            radios.update((status.get("wlanradio") or {}).keys())
    # By number on an Internet Box 4 (wifi0_bcm, wl0), as the app's first fixtures were; by name on others, e.g. rad6g0.
    for radio in sorted(radios):
        match = re.fullmatch(r"wifi(\d+)_bcm", radio)
        capture.call("wifi.radio", id=int(match.group(1)) if match else radio)
    for access_point in sorted(access_points):
        match = re.fullmatch(r"wl(\d+)", access_point)
        capture.call("wifi.station_stats", id=int(match.group(1)) if match else access_point)
    for interface in ["veip0", "bridge", *sorted(access_points)]:
        capture.call("sysbus.net_dev_stats", interface=interface)

    # The Ethernet ports, until the first one the router doesn't have.
    ports = []
    for port in range(10):
        if capture.call("lan.ethernet_port", port=port) is None:
            break
        ports.append(port)

    # The devices: the event log of each Wi-Fi device and port, and each device's schedule.
    devices = home_devices(capture.entries)
    wifi = sorted({device["Key"] for device in devices if str(device.get("InterfaceName") or "").startswith("wl") and device.get("Key")})
    for mac in wifi + [f"ETH{port}" for port in ports]:
        capture.call("events.log", mac=mac)

    scheduled = set()
    for entry in capture.entries:
        if entry["function"] == "scheduler.complete_schedules" and entry["arguments"].get("schedule_type") == "ToD":
            for schedule in ((entry["answer"] or {}).get("data") or {}).get("scheduleInfo") or []:
                if isinstance(schedule, dict) and schedule.get("ID"):
                    scheduled.add(schedule["ID"])
    without = sorted({device["Key"] for device in devices if MAC.fullmatch(device.get("Key") or "")} - scheduled)
    for mac in sorted(scheduled) + without[:1]:
        capture.call("scheduler.device_schedule", mac=mac)

    for answer in capture.answers("/sysbus/ToD:listMST"):
        for limit in (answer.get("data") or {}).get("ids") or []:
            capture.call("mst.config", id=limit)
            capture.call("mst.stats", id=limit)

    for answer in capture.answers("/sysbus/WireGuard/Server/default/Client:_get"):
        for client_status in (answer.get("status") or {}).values():
            if isinstance(client_status, dict) and client_status.get("Alias"):
                capture.call("wireguard.client_status", alias=client_status["Alias"])

    missing = [
        catalog.key(method) for method in functions if not any(entry["function"] == catalog.key(method) for entry in capture.entries)
    ]
    for function in missing:
        print(f"Not recorded: {function} (the router has nothing to call it with)")
    return capture, info


def home_devices(entries: list[dict]) -> list[dict]:
    """The devices on the home network, from the answer devices.summary reads: Devices get("lan and not self")."""
    found = []
    for entry in entries:
        call = entry["call"]
        if call["path"] == "/ws" and (call["body"] or {}).get("method") == "get" and (call["body"] or {}).get("service") == "Devices":
            if ((call["body"].get("parameters") or {}).get("expression")) == "lan and not self" and isinstance(entry["answer"], dict):
                found += [device for device in entry["answer"].get("status") or [] if isinstance(device, dict)]
    return found


# ── Hand-written entries ───────────────────────────────────────────────


def hand_written(entries: list[dict]) -> list[dict]:
    """The entries with two device schedules added, made from a recorded one, for devices without a schedule: one the
    schedule blocks right now, and one an override allows until it's set back, although the schedule blocks it. The
    list of all schedules (scheduler.complete_schedules("ToD")) gets them too, so its entry is hand-written as well."""
    schedules = [entry for entry in entries if entry["function"] == "scheduler.device_schedule" and (entry["answer"] or {}).get("status")]
    if not schedules:
        print("No recorded schedule to make the hand-written ones from.")
        return entries
    # The schedule with the most periods, e.g. the test schedule the owner set up for the capture.
    template = max(schedules, key=lambda entry: len(entry["answer"]["data"]["scheduleInfo"].get("schedule") or []))
    template_mac = template["arguments"]["mac"]
    # Devices that are connected, if there are enough, so the demo shows them.
    recorded = {entry["arguments"].get("mac") for entry in entries if entry["function"] == "scheduler.device_schedule"}
    devices = [device for device in home_devices(entries) if MAC.fullmatch(device.get("Key") or "") and device["Key"] not in recorded]
    macs = [device["Key"] for device in sorted(devices, key=lambda device: (device.get("Active") is not True, device["Key"]))][:2]
    blocked_all_week = [{"begin": 0, "end": WEEK, "state": "Disable"}]
    variants = [
        {"value": "Disable", "override": "", "temporaryOverride": False, "schedule": blocked_all_week},
        {"value": "Enable", "override": "Enable", "temporaryOverride": False, "schedule": blocked_all_week},
    ]

    def for_device(value: dict, mac: str, changes: dict) -> dict:
        """A copy for another device, with the changes to the keys it has."""
        copied = json.loads(json.dumps(value).replace(template_mac, mac))
        info = copied["answer"]["data"]["scheduleInfo"] if "answer" in copied else copied
        info.update({key: change for key, change in {"enable": True, **changes}.items() if key in info})
        return copied

    result = list(entries)
    made = []
    for mac, changes in zip(macs, variants, strict=False):
        entry = for_device(template, mac, changes)
        entry["source"] = "hand-written"
        result.append(entry)
        made.append((mac, changes))
    for index, entry in enumerate(result):
        if not made or entry["function"] != "scheduler.complete_schedules" or entry["arguments"].get("schedule_type") != "ToD":
            continue
        listed = (entry["answer"] or {}).get("data", {}).get("scheduleInfo")
        item = next((item for item in listed or [] if isinstance(item, dict) and item.get("ID") == template_mac), None)
        if item is None:
            continue
        entry = copy.deepcopy(entry)
        for mac, changes in made:
            entry["answer"]["data"]["scheduleInfo"].append(for_device(item, mac, changes))
        entry["source"] = "hand-written"
        result[index] = entry
    return result


# ── Checking for personal data ─────────────────────────────────────────

# Values of these keys are names wherever they are. Name and Alias are names in devices, as the anonymizer has them
# (Alias in VPN clients too), except the names the router gives devices itself.
NAME_KEYS = {"DeviceName", "DiscoveredDeviceName", "FriendlyName", "HostName", "Location", "Owner", "SSID", "UserFriendlyName"}
# Text that may hold a name: what's left of it is listed for the review.
REVIEW_KEYS = {"Alias", "Comment", "Description", "Label", "Location", "Name", "Note", "Owner", "Title"}
DEVICE_KEYS = ("Key", "PhysAddress", "MACAddress")
ID_KEY = re.compile(r"(?i).*(serial|uniqueid|duid|clientid|provisioning|loid|ponid|registration|nasidentifier).*")
STAND_IN = re.compile(r"(Device|Network) [0-9]+|SN[0-9]{10}|host[0-9]+\.example\.net|user[0-9]+")


def public_text() -> str:
    """Text that's public already: pyinternetbox's code and docs, and this repository's docs. Names found there, such
    as "ETH4" or "DECT", aren't personal."""
    paths = [*PYINTERNETBOX.glob("internetbox_client/**/*.py"), *PYINTERNETBOX.glob("docs/**/*.md"), *(ROOT / "docs").glob("*.md")]
    return "\n".join(path.read_text(errors="replace") for path in paths)


def is_device(value: dict) -> bool:
    """Wider than the anonymizer's devices: also objects with a MAC address in PhysAddress or MACAddress."""
    return any(isinstance(value.get(key), str) and (MAC.fullmatch(value[key]) or UUID.search(value[key])) for key in DEVICE_KEYS)


def personal(values: list[object]) -> dict[str, set[str]]:
    """What's personal in the router's answers, by kind."""
    found: dict[str, set[str]] = {
        kind: set() for kind in ("MAC address", "IPv4 address", "IPv6 prefix", "ID", "name", "e-mail", "secret", "key")
    }

    def text(string: str, key: str | None) -> None:
        for match in MAC.finditer(string):
            mac = match.group(0).upper().replace("-", ":")
            if mac not in ("00:00:00:00:00:00", "FF:FF:FF:FF:FF:FF"):
                found["MAC address"].add(mac)
        for match in IPV4.finditer(string):
            if is_public_ipv4(match.group(0)) and not (key or "").endswith("Version"):
                found["IPv4 address"].add(match.group(0))
        for match in IPV6.finditer(string):
            address = parse_ipv6(match.group(0))
            if address is None or address.packed[:4] == b"\x20\x01\x0d\xb8":
                continue
            if 0x20 <= address.packed[0] <= 0x3F or 0xFC <= address.packed[0] <= 0xFD:
                found["IPv6 prefix"].add(":".join(address.exploded.split(":")[:3]))
        found["e-mail"].update(match.group(0).lower() for match in EMAIL.finditer(string))
        found["ID"].update(match.group(0).lower() for match in UUID.finditer(string) if match.group(0).strip("0-"))

    def name(value: object, owner: dict) -> None:
        if isinstance(value, str) and len(value) >= 3 and value != owner.get("Key") and not is_address(value) and HIDDEN not in value:
            found["name"].add(value)

    def walk(value: object, key: str | None, in_device: bool) -> None:
        if isinstance(value, dict):
            device = is_device(value)
            own = router_names(value) if device else set()
            named = device or (in_device and ("Source" in value or "ServiceName" in value) and not is_from_router(value))
            aliased = device or is_vpn_client(value)
            for child_key, child in value.items():
                text(child_key, None)
                if _is_secret(child_key, child) and isinstance(child, str) and len(child) >= 4 and child != HIDDEN:
                    found["secret"].add(child)
                if isinstance(child, str) and (
                    child_key in NAME_KEYS or (child not in own and ((child_key == "Name" and named) or (child_key == "Alias" and aliased)))
                ):
                    name(child, value)
                walk(child, child_key, in_device or device)
        elif isinstance(value, list):
            for child in value:
                walk(child, key, in_device)
        elif isinstance(value, str) and value and value != HIDDEN:
            text(value, key)
            if match := MDNS_INSTANCE.fullmatch(value) or MDNS_HOST.fullmatch(value):
                name(match.group(1), {})
            if key and key.lower().endswith("publickey") and len(value) >= 16:
                found["key"].add(value)
            if key and ID_KEY.fullmatch(key) and len(value) >= 6 and not MAC.fullmatch(value):
                found["ID"].add(value)

    for value in values:
        walk(value, None, False)
    if os.environ.get("IB_PASSWORD"):
        found["secret"].add(os.environ["IB_PASSWORD"])
    known = public_text()
    found["name"] = {value for value in found["name"] if not re.search(r"(?<![0-9A-Za-z])" + re.escape(value) + r"(?![0-9A-Za-z])", known)}
    return found


def forms(kind: str, value: str) -> list[re.Pattern]:
    """The ways a value could be written in the output."""
    if kind == "MAC address":
        pairs = value.split(":")
        return [re.compile(re.escape(separator.join(pairs)), re.IGNORECASE) for separator in (":", "-", "")]
    if kind == "IPv4 address":
        octets = value.split(".")
        written = [value, "-".join(octets), ".".join(reversed(octets))]
        return [re.compile(r"(?<![0-9])" + re.escape(form) + r"(?![0-9])") for form in written]
    if kind == "IPv6 prefix":
        groups = value.split(":")
        compressed = ":".join(group.lstrip("0") or "0" for group in groups)
        return [re.compile(re.escape(form) + ":", re.IGNORECASE) for form in {value, compressed}]
    if kind == "name":
        # As the anonymizer finds names in text: whole words, also with "_" for the characters other than letters and
        # digits.
        return [re.compile(r"(?<![0-9A-Za-z])" + name_pattern(value) + r"(?![0-9A-Za-z])")]
    return [re.compile(re.escape(value), re.IGNORECASE)]


def strings(output: list[dict]) -> list[tuple[str, str, str | None]]:
    """Every string in the output, keys too: the string, where it is, and its key."""
    found: list[tuple[str, str, str | None]] = []

    def walk(value: object, path: str, key: str | None) -> None:
        if isinstance(value, dict):
            for child_key, child in value.items():
                found.append((child_key, f"{path}/{child_key} (key)", None))
                walk(child, f"{path}/{child_key}", child_key)
        elif isinstance(value, list):
            for index, child in enumerate(value):
                walk(child, f"{path}[{index}]", key)
        elif isinstance(value, str):
            found.append((value, path, key))

    for entry in output:
        walk(entry, entry["function"], None)
    return found


def leaks(output: list[dict], found: dict[str, set[str]]) -> list[str]:
    """Where personal values are left in the output, masked: "name 'An…' (12 characters) in 2 places, e.g. …"."""
    everything = strings(output)
    problems = []
    for kind, values in found.items():
        for value in sorted(values):
            patterns = forms(kind, value)
            places = [
                path
                for string, path, key in everything
                if not (kind == "name" and key in KEEP_TEXT_KEYS) and any(pattern.search(string) for pattern in patterns)
            ]
            if places:
                # Never a character of a secret or a key.
                shown = "" if kind in ("secret", "key") else f" {value[:4] if kind == 'IPv6 prefix' else value[:2]!r}…"
                problems.append(f"{kind}{shown} ({len(value)} characters) in {len(places)} places, e.g. {places[0]}")
    return problems


def for_review(output: list[dict]) -> dict[str, str]:
    """Text left in the output that may hold a name, with where it first is: names of things that aren't devices,
    descriptions. It's not in pyinternetbox or the docs, it isn't a name the router gives a device itself, such as
    "Device-11", and it isn't an identifier such as "ETH0" or "Account1": the Key of its device, or the key it's under."""
    known = public_text()
    left: dict[str, str] = {}

    def walk(value: object, path: str, parent_key: str | None, device_key: object, own: set[str]) -> None:
        if isinstance(value, dict):
            if "Function" in value:
                return  # what a device can do, e.g. "setName"
            device_key = value.get("Key", device_key)
            own = router_names(value) if "Names" in value else own
            for key, child in value.items():
                if (
                    key in REVIEW_KEYS
                    and isinstance(child, str)
                    and len(child) >= 3
                    and child not in (device_key, parent_key)
                    and child not in own
                    and not STAND_IN.fullmatch(child)
                    and not is_address(child)
                    and child != HIDDEN
                    and not re.search(r"(?<![0-9A-Za-z])" + re.escape(child) + r"(?![0-9A-Za-z])", known)
                ):
                    left.setdefault(child, f"{path}/{key}")
                walk(child, f"{path}/{key}", key, device_key, own)
        elif isinstance(value, list):
            for index, child in enumerate(value):
                walk(child, f"{path}[{index}]", parent_key, device_key, own)

    for entry in output:
        walk(entry["answer"], entry["function"], None, None, set())
    return left


# ── Main ───────────────────────────────────────────────────────────────


def anonymized(entries: list[dict]) -> list[dict]:
    """The entries with personal data replaced, all together. Not in the function's name: it's ours."""
    output = Anonymizer().anonymize([{key: value for key, value in entry.items() if key != "function"} for entry in entries])
    return [{"function": entry["function"], **result} for entry, result in zip(entries, output, strict=True)]


def call_shape(entry: dict) -> str:
    """An entry's call with its arguments' values, MAC addresses and UUIDs taken out."""
    text = json.dumps(entry["call"], sort_keys=True)
    values = {str(value) for value in entry["arguments"].values() if isinstance(value, str) and value}
    for value in sorted(values | {value.upper() for value in values}, key=len, reverse=True):
        text = text.replace(json.dumps(value)[1:-1], "<argument>")
    return UUID.sub("<uuid>", MAC.sub("<mac>", text))


def changed_calls(entries: list[dict], output: list[dict]) -> list[str]:
    """Calls the anonymizer changed other than where they hold an argument, a MAC address or a UUID. DemoRouter
    wouldn't find their answers, since the app sends the router's own names, e.g. "lan" in NeMo/Intf/lan:getMIBs."""
    return [
        f"{entry['function']}: {json.dumps(result['call'])[:200]}"
        for entry, result in zip(entries, output, strict=True)
        if call_shape(entry) != call_shape(result)
    ]


def main() -> int:
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("--output", type=Path, help="the file to write (default: the model's file in DemoRouter's Fixtures)")
    args = parser.parse_args()
    if not os.environ.get("IB_PASSWORD"):
        sys.exit("Set IB_PASSWORD to the router's password.")

    # DNS servers other than the router's answer internetbox.swisscom.ch with public addresses. The router answers on
    # the IPv4 one, but not on the IPv6 one, and requests doesn't fall back (08, H1 to H3).
    urllib3.util.connection.allowed_gai_family = lambda: socket.AF_INET
    client = InternetBoxClient()
    client._sm.application_name = APPLICATION_NAME
    try:
        capture, info = record(client)
    finally:
        client._sm.close()

    model, firmware = info.get("ModelName") or "unknown", info.get("SoftwareVersion") or ""
    found = personal([entry["answer"] for entry in capture.entries] + [entry["call"] for entry in capture.entries])
    output = anonymized(capture.entries)
    changed = changed_calls(capture.entries, output)
    output = hand_written(output)
    document = {"model": model, "firmware": firmware, "date": datetime.date.today().isoformat(), "entries": output}
    text = json.dumps(document, indent=1, ensure_ascii=False, sort_keys=True) + "\n"

    functions = Counter(entry["function"] for entry in output)
    print(f"{len(output)} entries for {len(functions)} functions from {model} ({firmware}).")
    print("Personal values found and replaced: " + ", ".join(f"{len(values)} {kind}" for kind, values in found.items()))
    review = for_review(output)
    if review:
        print("\nLeft as they are; check they aren't personal:")
        for value, path in sorted(review.items(), key=lambda item: item[1]):
            print(f"  {value!r} at {path}")
    problems = leaks(output, found) + [f"The anonymizer changed a call: {line}" for line in changed]
    if problems:
        draft = ROOT / f"{model}.local.json"
        draft.write_text(text)
        print("\n".join(["", "Personal data is left in the output, or calls were changed:", *problems, "", f"Written to {draft} only."]))
        return 1
    path = args.output or FIXTURES / f"{model}.json"
    path.write_text(text)
    print(f"Written to {path}. Review it before it's committed: it goes into a public repository.")
    return 0


if __name__ == "__main__":
    sys.exit(main())

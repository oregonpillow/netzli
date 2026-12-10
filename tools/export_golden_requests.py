"""Export the golden requests: the HTTP requests pyinternetbox sends for each function the app uses (07, P0.3).

For each function the generator's map puts in the app (Everyday, Advanced or Internal), it calls the Python method with
sample arguments against a fake router that answers from a script, and records every request it makes: the verb, the
path, the JSON body and whether it needs the login. It writes them with the answers and any ValueError to
Fixtures/golden-requests.json (02, Testing). The Swift tests send the same arguments through FunctionRegistry and check
that the requests are the same.

Run it in pyinternetbox's environment, with a pyinternetbox checkout next to this repository, like gen_feature_catalog.py:

    cd ../pyinternetbox
    uv run python ../netzli/tools/export_golden_requests.py

Answers: a method that reads an answer gets one written here by hand, the smallest it accepts, in the router's shape.
Calls whose answer the method passes on unread get {"status": true}. The answers are served with sorted keys: where a
method goes through an object's entries, the Swift port goes through them sorted, so both send their requests in the
same order.

Requests a method sends at once, from a thread pool (e.g. wifi.set_network's saves), are sent one task after the other
here, in the order the tasks are started, and each is marked with its task's number ("task"). The Swift port sends them
at once too, so its test lets the requests of different tasks come in any order, and those of one task in order.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import subprocess
import sys
import tempfile
from concurrent.futures import Future
from contextlib import ExitStack
from dataclasses import dataclass, field
from pathlib import Path
from unittest.mock import patch

import gen_feature_catalog as catalog
import internetbox_client
import requests
from internetbox_client.client import InternetBoxClient
from internetbox_client.utils.APIClient import _router_errors

OUTPUT = Path(__file__).resolve().parent.parent / "Fixtures/golden-requests.json"


@dataclass(frozen=True)
class Failure:
    """An HTTP error answer, e.g. 500 with the router's reasons."""

    http_status: int
    body: object


@dataclass
class Case:
    """A call of a function, with the router's answers in order. answers=None answers {"status": true} to every call."""

    function: str
    arguments: dict = field(default_factory=dict)
    answers: list | None = None
    note: str = ""
    fails: bool = False


# ── Answers ───────────────────────────────────────────────────────────

OK = {"status": True}
NULL = {"status": None}
MAC = "AA:BB:CC:DD:EE:FF"
OTHER_MAC = "11:22:33:44:55:66"
WEEK = 7 * 86400
REASONS = {"status": None, "errors": [{"error": 196639, "description": "Function execution failed", "info": "set"}]}


def schedule(**info: object) -> dict:
    """A device's internet access schedule, as getSchedule answers: on, allowing access now, without an override."""
    return {"status": True, "data": {"scheduleInfo": {"ID": MAC, "enable": True, "value": "Enable", "override": "", **info}}}


NO_SCHEDULE = {"status": False}


def time_limits(*ids: str) -> dict:
    """listMST's answer: the IDs of the daily time limits."""
    return {"status": None, "data": {"ids": list(ids)}}


def leases(*reservations: tuple[str, str]) -> dict:
    """static_leases's answer, with these (MAC address, IP address) reservations. The router writes MAC addresses in
    lower case."""
    return {"status": [{"MACAddress": mac.lower(), "IPAddress": ip} for mac, ip in reservations]}


NIGHT = [{"begin": 3600, "end": 21600, "state": "Disable"}, {"begin": 90000, "end": 108000, "state": "Disable"}]


def wifi_schedule(schedule: list, enable: bool = False) -> dict:
    return {"status": True, "data": {"scheduleInfo": {"ID": "wl0", "enable": enable, "schedule": schedule, "value": "Enable"}}}


def wlan_mibs(access_points: dict[str, tuple[str, str, str, str]], mode: str = "WPA2-WPA3-Personal", **radios: dict) -> dict:
    """A getMIBs answer for access points given as name: (radio, band, SSID, password). Like the router's, the access
    points' RadioReference is empty: their radio is in "base"."""
    return {
        "status": {
            "wlanvap": {
                name: {
                    "SSID": ssid,
                    "SSIDAdvertisementEnabled": True,
                    "RadioReference": "",
                    "Security": {"KeyPassPhrase": password, "WEPKey": "", "ModeEnabled": mode},
                    "VAPStatus": "Up",
                    "ActiveAssociatedDeviceNumberOfEntries": 2,
                }
                for name, (_, _, ssid, password) in access_points.items()
            },
            "wlanradio": {
                radio: {"OperatingFrequencyBand": band, "Channel": 36 if band == "5GHz" else 6, **radios.get(radio, {})}
                for radio, band, _, _ in access_points.values()
            },
            "base": {name: {"LLIntf": {radio: {"Name": radio}}} for name, (radio, *_) in access_points.items()},
        }
    }


WL0 = ("wifi0_bcm", "5GHz", "Home", "Old-Password-1")
WL1 = ("wifi1_bcm", "2.4GHz", "Home", "Old-Password-1")
WLGUEST2 = ("wifi1_bcm", "2.4GHz", "Visitors", "Guest-Password-1")
LAN = wlan_mibs({"wl0": WL0, "wl1": WL1})
# The guest interface also lists the 5 GHz access point.
GUEST = wlan_mibs({"wlguest2": WLGUEST2, "wl0": WL0})
# The bands with their own names.
LAN_SEPARATE = wlan_mibs({"wl0": WL0, "wl1": ("wifi1_bcm", "2.4GHz", "Home-2.4", "Old-Password-1")})
LAN_5GHZ_ONLY = wlan_mibs({"wl0": WL0})
CHANNELS = {
    "wifi0_bcm": {
        "Channel": 52,
        "AutoChannelEnable": True,
        "PossibleChannels": "36,40,44,48,52,56,60,64,100,104,108,112,116,120,124,128,132,136,140",
    },
    "wifi1_bcm": {"Channel": 6, "AutoChannelEnable": False, "PossibleChannels": "1,2,3,4,5,6,7,8,9,10,11"},
}
LAN_CHANNELS = wlan_mibs({"wl0": WL0, "wl1": WL1}, **CHANNELS)
WIFI_SETTINGS = {"status": None, "data": {"Enable": True, "ConfigurationMode": False, "WPSEnable": True}}
# An Internet Box 5 Pro answers in "status", with TempEnable, and its radios and access points have other names. Its
# 6 GHz Wi-Fi is its own, with its own channels (pyinternetbox's tests).
WIFI_SETTINGS_5_PRO = {"status": {"Enable": True, "Status": True, "TempEnable": True, "ConfigurationMode": False}}
VAP2G = ("rad2g0", "2.4GHz", "Home", "Old-Password-1")
VAP5G = ("rad5g0", "5GHz", "Home", "Old-Password-1")
VAP6G = ("rad6g0", "6GHz", "Home", "Old-Password-1")
CHANNELS_5_PRO = {
    "rad6g0": {
        "Channel": 53,
        "AutoChannelEnable": True,
        "PossibleChannels": "1,5,9,13,17,21,25,29,33,37,41,45,49,53,57,61,65,69,73,77,81,85,89,93",
    }
}
LAN_5_PRO = wlan_mibs({"vap2g0priv": VAP2G, "vap5g0priv": VAP5G, "vap6g0priv": VAP6G}, **CHANNELS_5_PRO)
GUEST_5_PRO = wlan_mibs({"vap2g0guest": ("rad2g0", "2.4GHz", "Visitors", "Guest-Password-1")})
WIFI_OFF = {"status": None, "data": {"Enable": False, "ConfigurationMode": False, "WPSEnable": True}}
WIFI_COMBINED = {"status": None, "data": {"Enable": True, "ConfigurationMode": True, "WPSEnable": True}}
SSIDS = {
    "status": {
        "priv5g": {"Band": "5", "PersistentEnable": True},
        "priv6g": {"Band": "6", "PersistentEnable": True},
        "guest6g": {"Band": "6", "PersistentEnable": False},
    }
}
SSIDS_WITHOUT_6GHZ = {"status": {"priv5g": {"Band": "5", "PersistentEnable": True}}}

DEVICES = {
    "status": [
        {
            "Key": MAC,
            "Name": "iPhone",
            "DeviceType": "smartphone",
            "Active": True,
            "IPAddress": "192.168.1.20",
            "InterfaceName": "wl0",
            "OperatingFrequencyBand": "5GHz",
            "SignalStrength": -52,
            "Manufacturer": "",
            "MACVendor": "Apple, Inc.",
            "LastConnection": "2026-11-22T08:39:48Z",
        },
        {
            "Key": OTHER_MAC,
            "Name": "NAS",
            "DeviceType": "storage",
            "Active": False,
            "IPAddress": "",
            "InterfaceName": "ETH4",
            "LastConnection": "2026-11-20T18:02:11Z",
        },
    ]
}

WIREGUARD_ON = {"status": {"WireGuard.": {"Enable": True, "Status": "Enabled"}}}
WIREGUARD_OFF = {"status": {"WireGuard.": {"Enable": False, "Status": "Disabled"}}}
CLIENTS = {
    "status": {
        "WireGuard.Server.1.Client.1.": {"Alias": "laptop", "Enable": True, "IntranetAccess": True},
        "WireGuard.Server.1.Client.": {},
    }
}


def servers(name: str | None, port: int = 51820, enable: bool = False) -> dict:
    """server_status's answer, with a server of this name, or none."""
    found = {"WireGuard.Server.1.": {"Alias": name, "Enable": enable, "ListenPort": port}} if name else {}
    return {"status": {**found, "WireGuard.Server.": {}}}


# Port forwarding rules as the router lists them: for UDP port 51820 to a WireGuard server of one's own, for a game
# (TCP), one a device opened itself with UPnP, and one of the router's own, which the web UI doesn't show.
WIREGUARD_RULE = {
    "Id": "webui_wireguard",
    "Origin": "webui",
    "Description": "wireguard",
    "Status": "Enabled",
    "SourceInterface": "data",
    "SourcePrefix": "",
    "Protocol": "17",
    "ExternalPort": "51820",
    "InternalPort": "51820",
    "DestinationIPAddress": "192.168.1.30",
    "UPnPV1Compat": False,
    "Enable": True,
}
WIREGUARD_RULE_OFF = {**WIREGUARD_RULE, "Status": "Disabled", "Enable": False}
GAME_RULE = {
    **WIREGUARD_RULE,
    "Id": "webui_minecraft",
    "Description": "minecraft",
    "Protocol": "6",
    "ExternalPort": "25565",
    "InternalPort": "25565",
    "DestinationIPAddress": "192.168.1.20",
}
UPNP_RULE = {**GAME_RULE, "Id": "upnp_3074", "Origin": "upnp", "Description": "Xbox", "ExternalPort": "3074", "InternalPort": "3074"}
ROUTER_RULE = {**GAME_RULE, "Id": "internal_toolkit", "Origin": "internal", "Description": "toolkit", "Enable": False}


def forwards(*rules: dict) -> dict:
    """port_forwarding's answer, with these rules."""
    return {"status": {rule["Id"]: rule for rule in rules}}


NOT_FOUND = {"status": None, "errors": [{"error": 196618, "description": "Object or parameter not found", "info": "_get"}]}


LAN_IP = {"status": None, "data": {"Address": "192.168.1.1"}}
WAN = {"status": True, "data": {"IPAddress": "203.0.113.5"}}
CONFIG = {
    "status": "[Interface]\nPrivateKey = cHJpdmF0ZS1rZXk=\nAddress = 10.0.1.3/32\nDNS = 192.168.1.1\n\n"
    "[Peer]\nPublicKey = cHVibGljLWtleQ==\nAllowedIPs = 0.0.0.0/0\nEndpoint = 203.0.113.5:51820\n"
}

BACKUP = base64.b64encode(b"Netzli golden test: not a real configuration backup.").decode() + "\n"
RESTORED = "<script>parent.fire('sah:models:System:state', 'restore-success');</script>"
NOT_RESTORED = "<script>parent.fire('sah:models:System:state', 'restore-failed');</script>"


def file_base64(text: str) -> str:
    return base64.b64encode(text.encode()).decode()


EVENTS = [
    {"service": "Devices.Device", "event": "wifi_device_updated"},
    {"service": f"Devices.Device.{MAC}", "event": "network", "data": {"types": "network"}},
    {"handler": "NMC.Wifi"},
]

# ── Cases ─────────────────────────────────────────────────────────────

CASES = [
    # devices
    Case("devices.block", {"mac": "aa-bb-cc-dd-ee-ff"}, [NO_SCHEDULE, OK, OK, OK], "without a schedule"),
    Case("devices.block", {"mac": MAC}, [schedule(enable=False), OK, OK, OK], "with a schedule"),
    Case("devices.block", {"mac": MAC}, [schedule(override="Enable"), OK, OK, OK, OK], "with an override that allows access"),
    Case(
        "devices.block",
        {"mac": MAC},
        [schedule(temporaryOverride=True, value="Enable"), OK, OK, OK, OK],
        "with an override that allows access until the schedule changes",
    ),
    Case(
        "devices.block",
        {"mac": MAC},
        [schedule(temporaryOverride=True, value="Disable"), OK, OK, OK],
        "with an override that blocks until the schedule changes",
    ),
    Case("devices.block", {"mac": "AA:BB:CC:DD:EE"}, [], fails=True),
    Case("devices.get"),
    Case("devices.get", {"expression": "lan and not self", "flags": "no_actions"}),
    Case("devices.info"),
    Case("devices.memory_status"),
    Case("devices.network_xt"),
    Case("devices.remove", {"mac": MAC}, [{"status": {"Key": MAC, "Active": True}}], "connected", fails=True),
    Case(
        "devices.remove",
        {"mac": "aa:bb:cc:dd:ee:ff"},
        [
            {"status": {"Key": MAC, "Active": False}},
            leases((MAC, "192.168.1.20")),
            OK,
            leases((MAC, "10.128.0.20")),
            OK,
            schedule(),
            OK,
            OK,
            time_limits("aabbccddeeff"),
            OK,
            OK,
        ],
        "with reservations on both networks, a schedule and a time limit",
    ),
    Case(
        "devices.remove",
        {"mac": MAC},
        [
            {"status": {"Key": MAC, "Active": False}},
            leases((OTHER_MAC, "192.168.1.21")),
            leases((MAC, "10.128.0.20")),
            OK,
            NO_SCHEDULE,
            OK,
            time_limits(),
            OK,
        ],
        "with a reservation on the guest Wi-Fi",
    ),
    Case(
        "devices.remove",
        {"mac": MAC},
        [
            {"status": {"Key": MAC, "Active": False}},
            leases((OTHER_MAC, "192.168.1.21")),
            NULL,
            NO_SCHEDULE,
            OK,
            time_limits("112233445566"),
            OK,
        ],
        "without other settings",
    ),
    Case("devices.rename", {"key": "aa:bb:cc:dd:ee:ff", "name": "Anna's iPhone"}),
    Case("devices.rename", {"key": "ETH4", "name": "Office"}, note="a key that isn't a MAC address"),
    Case("devices.set_type", {"key": "aa-bb-cc-dd-ee-ff", "device_type": "smartphone"}),
    Case("devices.set_type", {"key": MAC, "device_type": "toaster"}, [], fails=True),
    Case("devices.summary", answers=[DEVICES]),
    Case(
        "devices.unblock",
        {"mac": MAC},
        [schedule(value="Disable"), OK, time_limits("aabbccddeeff"), OK, OK],
        "with a schedule and a time limit",
    ),
    Case("devices.unblock", {"mac": MAC}, [NO_SCHEDULE, time_limits("112233445566"), OK], "without either"),
    Case("devices.wake_on_lan", {"mac": "aabb.ccdd.eeff"}),
    Case("devices.wake_on_lan", {"mac": "AA:BB:CC:DD:EE:GG"}, [], fails=True),
    # sysbus
    Case("sysbus.mibs"),
    Case("sysbus.mibs", {"flag": "eth && lan"}),
    Case("sysbus.net_dev_stats"),
    Case("sysbus.net_dev_stats", {"interface": "bridge"}),
    Case("sysbus.time"),
    Case("sysbus.veip"),
    # mitigation
    Case("mitigation.status"),
    # nmc
    Case("nmc.backup", answers=[BACKUP]),
    Case("nmc.ip_conflicts"),
    Case("nmc.lan_ip"),
    Case("nmc.reboot"),
    Case("nmc.reboot", {"reason": "Netzli"}),
    Case("nmc.reboot_history"),
    Case("nmc.reboot_info"),
    Case("nmc.restore", {"file_base64": file_base64(BACKUP)}, [RESTORED]),
    Case("nmc.restore", {"file_base64": file_base64(BACKUP.replace("\n", "\r\n"))}, [RESTORED], "saved on Windows"),
    Case("nmc.restore", {"file_base64": file_base64(BACKUP)}, [NOT_RESTORED], "not confirmed", fails=True),
    Case("nmc.restore", {"file_base64": file_base64("Not a backup!\n")}, [], "not a backup", fails=True),
    Case("nmc.status"),
    Case("nmc.wan_status"),
    Case("nmc.wan_status", {"details": True}),
    # dns
    Case("dns.set_device_servers", {"servers": ["1.1.1.1", " 9.9.9.9 "]}),
    Case("dns.set_device_servers", {"servers": []}),
    Case("dns.set_device_servers", {"servers": ["1.1.1.1", "9.9.9.9", "8.8.8.8"]}, [], fails=True),
    Case("dns.set_device_servers", {"servers": ["2606:4700:4700::1111"]}, [], fails=True),
    Case("dns.set_device_servers", {"servers": ["dns.google"]}, [], fails=True),
    Case("dns.set_device_servers", {"servers": ["01.1.1.1"]}, [], fails=True),
    Case("dns.set_device_servers_ipv6", {"servers": ["2606:4700:4700:0:0:0:0:1111", "2620:FE::FE"]}),
    Case("dns.set_device_servers_ipv6", {"servers": []}),
    Case("dns.set_device_servers_ipv6", {"servers": ["1.1.1.1"]}, [], fails=True),
    Case("dns.user"),
    Case("dns.user_ipv6"),
    # wifi
    Case("wifi.activation_timer"),
    Case("wifi.guest"),
    Case("wifi.radio", {"id": 0}),
    Case("wifi.radio", {"id": 2}),
    Case("wifi.radio", {"id": "1"}),
    Case("wifi.radio", {"id": "rad6g0"}),
    Case("wifi.radio", {"id": "rad5g0:scan"}, [], fails=True),
    Case("wifi.radio", {"id": -1}, [], fails=True),
    Case("wifi.scan", {"id": 1}),
    Case("wifi.scan", {"id": "rad6g0"}),
    Case("wifi.search_channel", {"band": "5GHz"}, [LAN_CHANNELS, OK]),
    Case("wifi.search_channel", {"band": "2.4GHz"}, [LAN_CHANNELS], "channel set by hand", fails=True),
    Case("wifi.search_channel", {"band": "2.4GHz"}, [LAN_5GHZ_ONLY], "no such band", fails=True),
    Case("wifi.search_channel", {"band": "6GHz"}, [LAN], "no such band", fails=True),
    Case("wifi.search_channel", {"band": "6GHz"}, [LAN_5_PRO, OK], "an Internet Box 5 Pro"),
    Case("wifi.set_band_enabled", {"band": "2.4GHz", "enable": False}, [LAN, NULL]),
    Case("wifi.set_band_enabled", {"band": "5GHz", "enable": True}, [LAN, NULL]),
    Case("wifi.set_band_enabled", {"band": "6GHz", "enable": False}, [LAN_5_PRO, NULL], "an Internet Box 5 Pro"),
    Case("wifi.set_band_enabled", {"band": "6GHz", "enable": False}, [LAN], "no such band", fails=True),
    Case("wifi.set_band_enabled", {"band": "5GHz", "enable": False}, [LAN, {"status": False}], "refused", fails=True),
    Case("wifi.set_band_enabled", {"band": "5GHz", "enable": False}, [LAN, REASONS], "refused with reasons", fails=True),
    Case("wifi.set_channel", {"band": "5GHz", "channel": 36, "bandwidth": "80MHz"}, [LAN_CHANNELS, NULL]),
    Case("wifi.set_channel", {"band": "2.4GHz", "channel": "auto"}, [LAN_CHANNELS, NULL]),
    Case("wifi.set_channel", {"band": "2.4GHz", "channel": 11, "bandwidth": "20MHz"}, [LAN_CHANNELS, NULL]),
    Case("wifi.set_channel", {"band": "2.4GHz", "channel": 13}, [LAN_CHANNELS], "not one of the radio's channels", fails=True),
    Case(
        "wifi.set_channel",
        {"band": "2.4GHz", "channel": 13},
        [wlan_mibs({"wl0": WL0, "wl1": WL1}, wifi1_bcm={"PossibleChannels": ""}), NULL],
        "the radio doesn't list its channels",
    ),
    Case("wifi.set_channel", {"band": "5GHz", "channel": 140}, [LAN_CHANNELS], "not offered by the web UI", fails=True),
    Case("wifi.set_channel", {"band": "5GHz", "channel": 36, "bandwidth": "40MHz"}, [], fails=True),
    Case("wifi.set_channel", {"band": "6GHz", "channel": 37, "bandwidth": "160MHz"}, [LAN_5_PRO, NULL], "an Internet Box 5 Pro"),
    Case("wifi.set_channel", {"band": "6GHz", "channel": "auto", "bandwidth": "Auto"}, [LAN_5_PRO, NULL], "an Internet Box 5 Pro"),
    Case("wifi.set_channel", {"band": "6GHz", "channel": 36}, [LAN_5_PRO], "not one of the radio's channels", fails=True),
    Case(
        "wifi.set_channel",
        {"band": "6GHz", "channel": 37},
        [wlan_mibs({"vap6g0priv": VAP6G}, rad6g0={"PossibleChannels": ""})],
        "the radio doesn't list its channels",
        fails=True,
    ),
    Case("wifi.set_channel", {"band": "6GHz", "channel": 37, "bandwidth": "40MHz"}, [], fails=True),
    Case("wifi.set_channel", {"band": "6GHz", "channel": 37}, [LAN], "no such band", fails=True),
    Case("wifi.set_channel", {"band": "5GHz", "channel": 36}, [LAN_CHANNELS, {"status": False}], "refused", fails=True),
    Case("wifi.set_channel", {"band": "5GHz", "channel": 36}, [LAN_CHANNELS, REASONS], "refused with reasons", fails=True),
    Case("wifi.set_enabled", {"enable": False}, [WIFI_SETTINGS, OK]),
    Case("wifi.set_enabled", {"enable": True}, [{"status": {"Enable": False, "Status": False}}, OK], "without ConfigurationMode"),
    Case("wifi.set_enabled", {"enable": True}, [WIFI_SETTINGS_5_PRO, OK], "TempEnable: an Internet Box 5 Pro"),
    Case("wifi.set_guest_enabled", {"enable": True, "hours": 4}, [WIFI_SETTINGS, OK, OK]),
    Case("wifi.set_guest_enabled", {"enable": True}, [WIFI_SETTINGS, OK, OK]),
    Case("wifi.set_guest_enabled", {"enable": False}),
    Case("wifi.set_guest_enabled", {"enable": True}, [WIFI_OFF], "Wi-Fi off", fails=True),
    Case("wifi.set_guest_network", {"ssid": "Friends"}, [LAN, GUEST, NULL]),
    Case("wifi.set_guest_network", {"password": "New-Guest-Pass-2"}, [LAN, GUEST, NULL]),
    Case("wifi.set_guest_network", {"ssid": "Friends", "password": "New-Guest-Pass-2"}, [LAN, GUEST, NULL]),
    Case("wifi.set_guest_network", {}, [], fails=True),
    Case("wifi.set_guest_network", {"ssid": "Friends"}, [LAN, LAN], "no guest network", fails=True),
    Case("wifi.set_guest_network", {"ssid": "Home"}, [LAN, GUEST], "the Wi-Fi's name", fails=True),
    Case("wifi.set_guest_network", {"ssid": " Friends"}, [LAN, GUEST], fails=True),
    Case("wifi.set_guest_network", {"password": "Old-Password-1"}, [LAN, GUEST], "the Wi-Fi's password", fails=True),
    Case("wifi.set_guest_network", {"password": "short"}, [LAN, GUEST], fails=True),
    Case("wifi.set_guest_network", {"password": "only-lower-case-1"}, [LAN, GUEST], fails=True),
    Case("wifi.set_guest_network", {"ssid": "Friends"}, [LAN, GUEST, {"status": False}], "refused", fails=True),
    Case("wifi.set_network", {"ssid": "MyHome"}, [LAN, GUEST, NULL, SSIDS, OK, NULL], "both bands, and the 6 GHz network"),
    Case(
        "wifi.set_network",
        {"password": "New-Password-2", "visible": False},
        [LAN, GUEST, NULL, SSIDS_WITHOUT_6GHZ, NULL],
        "no 6 GHz network",
    ),
    Case(
        "wifi.set_network",
        {"ssid": "MyHome", "password": "New-Password-2"},
        [LAN, GUEST, NULL, SSIDS, Failure(500, REASONS), NULL],
        "the 6 GHz network refuses",
    ),
    Case(
        "wifi.set_network",
        {"ssid": "MyHome"},
        [LAN, GUEST, NULL, Failure(500, REASONS), NULL],
        "the 6 GHz network can't be read",
        fails=True,
    ),
    Case("wifi.set_network", {"ssid": "Home-2.4", "band": "2.4GHz"}, [LAN, GUEST, WIFI_SETTINGS, NULL], "one band"),
    Case(
        "wifi.set_network",
        {"password": "New-Password-2", "band": "5GHz"},
        [LAN_SEPARATE, GUEST, WIFI_SETTINGS, NULL, SSIDS, OK],
        "one band with its own name",
    ),
    Case("wifi.set_network", {"visible": False, "band": "5GHz"}, [LAN, GUEST, WIFI_SETTINGS, NULL, SSIDS, OK], "hide one band"),
    Case("wifi.set_network", {}, [], fails=True),
    Case("wifi.set_network", {"ssid": "MyHome", "band": "6GHz"}, [LAN, GUEST, WIFI_SETTINGS], "no such band", fails=True),
    Case("wifi.set_network", {"ssid": "MyHome"}, [LAN_5_PRO, GUEST_5_PRO, NULL, NULL, NULL], "an Internet Box 5 Pro: no copy"),
    Case("wifi.set_network", {"ssid": "Home-6", "band": "6GHz"}, [LAN_5_PRO, GUEST_5_PRO, WIFI_SETTINGS_5_PRO, NULL], "6 GHz"),
    Case(
        "wifi.set_network",
        {"password": "New-Password-2", "band": "5GHz"},
        [
            wlan_mibs({"vap2g0priv": VAP2G, "vap5g0priv": ("rad5g0", "5GHz", "Home-5", "Old-Password-1"), "vap6g0priv": VAP6G}),
            GUEST_5_PRO,
            WIFI_SETTINGS_5_PRO,
            NULL,
        ],
        "5 GHz on an Internet Box 5 Pro: no copy",
    ),
    Case("wifi.set_network", {"ssid": "MyHome"}, [wlan_mibs({}), wlan_mibs({})], "no Wi-Fi network", fails=True),
    Case("wifi.set_network", {"ssid": "MyHome", "band": "5GHz"}, [LAN, GUEST, WIFI_COMBINED], "bands share their settings", fails=True),
    Case("wifi.set_network", {"ssid": "MyHome", "band": "2.4GHz"}, [LAN_5GHZ_ONLY, GUEST, WIFI_SETTINGS], "no such band", fails=True),
    Case("wifi.set_network", {"ssid": "Visitors"}, [LAN, GUEST], "the guest Wi-Fi's name", fails=True),
    Case("wifi.set_network", {"ssid": "X"}, [LAN, GUEST], fails=True),
    Case("wifi.set_network", {"password": "Guest-Password-1"}, [LAN, GUEST], "the guest Wi-Fi's password", fails=True),
    Case("wifi.set_network", {"password": "Ünicode-Password-1"}, [LAN, GUEST], fails=True),
    Case(
        "wifi.set_network",
        {"password": "New-Password-2", "band": "5GHz"},
        [LAN, GUEST, WIFI_SETTINGS],
        "same name, different passwords",
        fails=True,
    ),
    Case(
        "wifi.set_network",
        {"password": "New-Password-2"},
        [wlan_mibs({"wl0": WL0, "wl1": WL1}, mode="None"), GUEST],
        "no encryption",
        fails=True,
    ),
    Case("wifi.set_network", {"ssid": "MyHome"}, [LAN, GUEST, {"status": False}, SSIDS, OK, NULL], "refused", fails=True),
    Case("wifi.set_network", {"ssid": "MyHome"}, [LAN, GUEST, NULL, SSIDS, OK, REASONS], "2.4 GHz refused", fails=True),
    Case("wifi.set_steering_enabled", {"enable": True}, [LAN, GUEST, OK]),
    Case("wifi.set_steering_enabled", {"enable": True}, [LAN_SEPARATE, GUEST], "bands with different names", fails=True),
    Case("wifi.set_steering_enabled", {"enable": False}),
    Case("wifi.ssid"),
    Case("wifi.station_stats", {"id": 0}),
    Case("wifi.station_stats", {"id": "1"}),
    Case("wifi.station_stats", {"id": "wlguest2"}),
    Case("wifi.station_stats", {"id": "vap5g0priv"}),
    Case("wifi.station_stats", {"id": "wl0:getMIBs"}, [], fails=True),
    Case("wifi.station_stats", {"id": -1}, [], fails=True),
    Case("wifi.status"),
    Case("wifi.steering"),
    Case("wifi.summary", answers=[WIFI_SETTINGS, LAN, GUEST]),
    # lan
    Case("lan.ethernet_port"),
    Case("lan.ethernet_port", {"port": 1}),
    # events
    Case("events.device_network", {"macs": ["aa:bb:cc:dd:ee:ff", OTHER_MAC]}),
    Case("events.ethernet_ports"),
    Case("events.ethernet_ports", {"ports": ["ETH1", "ETH4"]}),
    Case("events.log", {"mac": "aa:bb:cc:dd:ee:ff"}),
    Case("events.open_channel", {"events": EVENTS}),
    Case("events.poll", {"id": 12}),
    Case("events.subscribe", {"events": EVENTS[:1], "id": 12}),
    Case("events.unsubscribe", {"events": EVENTS[:1], "id": 12}),
    # wireguard
    Case("wireguard.add_client", {"name": "phone"}, [WIREGUARD_ON, CLIENTS, LAN_IP, WAN, servers("default"), OK, OK, CONFIG]),
    Case(
        "wireguard.add_client",
        {"name": "tablet", "endpoint": "myhome.ddns.net", "intranet_access": False},
        [WIREGUARD_ON, CLIENTS, LAN_IP, servers("default"), OK, OK, CONFIG],
    ),
    Case(
        "wireguard.add_client",
        {"name": "phone"},
        [WIREGUARD_ON, CLIENTS, LAN_IP, WAN, servers(None), OK, servers("default"), OK, OK, CONFIG],
        "no server yet",
    ),
    Case(
        "wireguard.add_client",
        {"name": "phone"},
        [WIREGUARD_ON, CLIENTS, LAN_IP, WAN, servers("default"), OK, OK, OK, OK],
        "no configuration",
        fails=True,
    ),
    Case(
        "wireguard.add_client",
        {"name": "phone"},
        [WIREGUARD_ON, CLIENTS, LAN_IP, WAN, servers("default"), OK, Failure(500, REASONS), OK],
        "the router refuses the settings",
        fails=True,
    ),
    Case("wireguard.add_client", {"name": "1phone"}, [], fails=True),
    Case("wireguard.add_client", {"name": "ph"}, [], fails=True),
    Case("wireguard.add_client", {"name": "phone", "endpoint": "my home"}, [], fails=True),
    Case("wireguard.add_client", {"name": "phone"}, [WIREGUARD_OFF], "WireGuard off", fails=True),
    Case("wireguard.add_client", {"name": "laptop"}, [WIREGUARD_ON, CLIENTS], "name taken", fails=True),
    Case(
        "wireguard.add_client",
        {"name": "phone"},
        [WIREGUARD_ON, CLIENTS, LAN_IP, {"status": True, "data": {"IPAddress": "0.0.0.0"}}],
        "no public IPv4 address",
        fails=True,
    ),
    Case("wireguard.add_client", {"name": "phone"}, [WIREGUARD_ON, CLIENTS, LAN_IP, WAN, servers("vpn")], "another server", fails=True),
    Case("wireguard.app_status"),
    Case("wireguard.client_status", {"alias": "laptop"}),
    Case("wireguard.clients"),
    Case("wireguard.delete_client", {"name": "laptop"}, [CLIENTS, OK]),
    Case("wireguard.delete_client", {"name": "phone"}, [CLIENTS], fails=True),
    Case("wireguard.server_status"),
    Case("wireguard.set_client", {"name": "laptop", "enabled": False}, [CLIENTS, OK]),
    Case("wireguard.set_client", {"name": "laptop", "intranet_access": False}, [CLIENTS, OK]),
    Case("wireguard.set_client", {"name": "laptop", "enabled": True, "intranet_access": True}, [CLIENTS, OK]),
    Case("wireguard.set_client", {"name": "laptop"}, [], fails=True),
    Case("wireguard.set_client", {"name": "phone", "enabled": False}, [CLIENTS], fails=True),
    Case("wireguard.set_server_enabled", {"enable": True}, [WIREGUARD_ON, servers("default"), forwards(GAME_RULE), servers("default"), OK]),
    Case("wireguard.set_server_enabled", {"enable": False}, [WIREGUARD_ON, OK]),
    Case(
        "wireguard.set_server_enabled",
        {"enable": True},
        [WIREGUARD_ON, servers(None), forwards(), servers(None), OK, servers("default"), OK],
        "no server yet",
    ),
    Case("wireguard.set_server_enabled", {"enable": True}, [WIREGUARD_OFF], "WireGuard off", fails=True),
    Case(
        "wireguard.set_server_enabled",
        {"enable": True},
        [WIREGUARD_ON, servers("vpn"), forwards(), servers("vpn")],
        "another server",
        fails=True,
    ),
    Case(
        "wireguard.set_server_enabled",
        {"enable": True},
        [WIREGUARD_ON, servers("default"), forwards(GAME_RULE, WIREGUARD_RULE)],
        "a rule for its port",
        fails=True,
    ),
    Case(
        "wireguard.set_server_enabled",
        {"enable": True},
        [WIREGUARD_ON, servers("default"), forwards({**WIREGUARD_RULE, "Protocol": "6,17"})],
        "a rule for its port, TCP and UDP",
        fails=True,
    ),
    Case(
        "wireguard.set_server_enabled",
        {"enable": True},
        [WIREGUARD_ON, servers("default"), forwards({**WIREGUARD_RULE, "ExternalPort": "51000-52000", "InternalPort": "51000-52000"})],
        "a rule for a range with its port",
        fails=True,
    ),
    Case(
        "wireguard.set_server_enabled",
        {"enable": True},
        [WIREGUARD_ON, servers("default"), forwards({**WIREGUARD_RULE, "Protocol": "6"}), servers("default"), OK],
        "a rule for its port, TCP only",
    ),
    Case(
        "wireguard.set_server_enabled",
        {"enable": True},
        [WIREGUARD_ON, servers("default"), forwards(WIREGUARD_RULE_OFF), servers("default"), OK],
        "a rule for its port that's off",
    ),
    Case(
        "wireguard.set_server_enabled",
        {"enable": True},
        [WIREGUARD_ON, servers("default"), forwards({**WIREGUARD_RULE, "Id": "upnp_1", "Origin": "upnp", "Description": "WireGuard"})],
        "a port a device opened itself",
        fails=True,
    ),
    Case(
        "wireguard.set_server_enabled",
        {"enable": True},
        [WIREGUARD_ON, servers("default", port=51821), forwards(WIREGUARD_RULE), servers("default", port=51821), OK],
        "a server on another port",
    ),
    Case(
        "wireguard.set_server_enabled",
        {"enable": True},
        [WIREGUARD_ON, servers(None), forwards(WIREGUARD_RULE)],
        "no server yet, a rule for the usual port",
        fails=True,
    ),
    # firewall
    Case("firewall.delete_dmz"),
    Case("firewall.delete_port_forwarding", {"name": "webui_minecraft"}),
    Case("firewall.dmz"),
    Case("firewall.enable_port_forwarding", {"name": "minecraft", "enable": False}, [forwards(GAME_RULE, WIREGUARD_RULE), OK, OK]),
    Case("firewall.enable_port_forwarding", {"name": "webui_minecraft"}, [forwards(GAME_RULE), OK, OK], "by its ID"),
    Case(
        "firewall.enable_port_forwarding",
        {"name": "minecraft"},
        [forwards({**GAME_RULE, "ExternalPort": "8000-8010", "InternalPort": "9000", "SourcePrefix": "198.51.100.0/24"}), OK, OK],
        "a range, from some addresses only",
    ),
    Case(
        "firewall.enable_port_forwarding",
        {"name": "Xbox", "enable": False},
        [forwards(GAME_RULE, UPNP_RULE), OK, OK],
        "a port a device opened itself",
    ),
    Case(
        "firewall.enable_port_forwarding",
        {"name": "wireguard"},
        [forwards(WIREGUARD_RULE_OFF), WIREGUARD_ON, servers("default"), OK, OK],
        "the VPN's port, the VPN off",
    ),
    Case(
        "firewall.enable_port_forwarding",
        {"name": "wireguard"},
        [forwards(WIREGUARD_RULE_OFF), WIREGUARD_ON, servers("default", enable=True)],
        "the VPN's port, the VPN on",
        fails=True,
    ),
    Case(
        "firewall.enable_port_forwarding",
        {"name": "wireguard"},
        [forwards({**WIREGUARD_RULE_OFF, "ExternalPort": "51800-51900"}), WIREGUARD_ON, servers("default", enable=True)],
        "a range with the VPN's port, the VPN on",
        fails=True,
    ),
    Case(
        "firewall.enable_port_forwarding",
        {"name": "wireguard"},
        [forwards(WIREGUARD_RULE_OFF), WIREGUARD_ON, servers("default", port=51821, enable=True), OK, OK],
        "the VPN on another port",
    ),
    Case(
        "firewall.enable_port_forwarding",
        {"name": "wireguard"},
        [forwards(WIREGUARD_RULE_OFF), WIREGUARD_OFF, OK, OK],
        "the VPN's port, WireGuard off",
    ),
    Case(
        "firewall.enable_port_forwarding",
        {"name": "wireguard"},
        [forwards(WIREGUARD_RULE_OFF), Failure(404, NOT_FOUND), OK, OK],
        "the VPN's port, a router without WireGuard",
    ),
    Case("firewall.enable_port_forwarding", {"name": "toolkit"}, [forwards(GAME_RULE, ROUTER_RULE)], "no such rule", fails=True),
    Case(
        "firewall.enable_port_forwarding",
        {"name": "internal_toolkit"},
        [forwards(GAME_RULE, ROUTER_RULE)],
        "one of the router's own",
        fails=True,
    ),
    Case(
        "firewall.enable_port_forwarding",
        {"name": "minecraft"},
        [forwards({**UPNP_RULE, "Description": "minecraft"}, {**GAME_RULE, "Id": "webui_game"})],
        "two rules of that name",
        fails=True,
    ),
    Case("firewall.ipv6_level"),
    Case("firewall.level"),
    Case("firewall.port_forwarding"),
    Case("firewall.set_dmz", {"destination_ip": "192.168.1.20"}),
    Case("firewall.set_ipv6_level", {"level": "High"}),
    Case("firewall.set_level", {"level": "Medium"}),
    Case(
        "firewall.set_port_forwarding",
        {"name": "minecraft", "destination_ip": "192.168.1.20", "external_port": "25565"},
        [WIREGUARD_ON, servers("default", enable=True), OK, OK],
    ),
    Case(
        "firewall.set_port_forwarding",
        {
            "name": "web",
            "destination_ip": "192.168.1.30",
            "external_port": "8080",
            "internal_port": "80",
            "protocol": "tcp",
            "enabled": False,
        },
    ),
    Case(
        "firewall.set_port_forwarding",
        {"name": "games", "destination_ip": "192.168.1.40", "external_port": "27015-27030", "protocol": "udp"},
        [WIREGUARD_OFF, OK, OK],
    ),
    Case(
        "firewall.set_port_forwarding",
        {"name": "games", "destination_ip": "192.168.1.40", "external_port": "27015-27030", "internal_port": "27015"},
        [WIREGUARD_ON, servers("default"), OK, OK],
    ),
    Case(
        "firewall.set_port_forwarding",
        {"name": "wireguard", "destination_ip": "192.168.1.30", "external_port": "51820", "protocol": "udp"},
        [WIREGUARD_ON, servers("default", enable=True)],
        "the VPN's port, the VPN on",
        fails=True,
    ),
    Case(
        "firewall.set_port_forwarding",
        {"name": "wireguard", "destination_ip": "192.168.1.30", "external_port": "51820", "protocol": "tcp"},
        note="the VPN's port, TCP only",
    ),
    Case(
        "firewall.set_port_forwarding",
        {"name": "games", "destination_ip": "192.168.1.40", "external_port": "27015-27030", "internal_port": "28000-28015"},
        [],
        fails=True,
    ),
    Case(
        "firewall.set_port_forwarding",
        {"name": "ping", "destination_ip": "192.168.1.40", "external_port": "7", "protocol": "icmp"},
        [],
        fails=True,
    ),
    Case("firewall.set_upnp_enabled", {"enable": True}),
    Case("firewall.set_upnp_enabled", {"enable": False}),
    Case("firewall.status"),
    # led
    Case("led.set", {"type": "Status"}),
    Case("led.set", {"type": "Wireless", "brightness": 0}),
    Case("led.status", {"type": "Status"}),
    Case("led.status", {"type": "Wireless"}),
    # dhcp
    Case("dhcp.add_static_lease", {"mac": "aa:bb:cc:dd:ee:ff", "ip": "192.168.1.20"}),
    Case("dhcp.add_static_lease", {"mac": MAC, "ip": "10.128.0.20", "pool": "guest"}),
    Case("dhcp.add_static_lease", {"mac": MAC, "ip": "192.168.1.20", "pool": "office"}, [], fails=True),
    Case("dhcp.add_static_lease", {"mac": "AA:BB:CC:DD:EE", "ip": "192.168.1.20"}, [], fails=True),
    Case("dhcp.change_static_lease", {"mac": "aa:bb:cc:dd:ee:ff", "ip": "192.168.1.21"}, [leases((MAC, "192.168.1.20")), OK]),
    Case(
        "dhcp.change_static_lease",
        {"mac": MAC, "ip": "10.128.0.21", "pool": "guest"},
        [leases((OTHER_MAC, "10.128.0.20"), (MAC, "10.128.0.30")), OK],
    ),
    Case(
        "dhcp.change_static_lease", {"mac": MAC, "ip": "192.168.1.21"}, [leases((OTHER_MAC, "192.168.1.20"))], "no reservation", fails=True
    ),
    Case("dhcp.change_static_lease", {"mac": MAC, "ip": "192.168.1.21"}, [NULL], "no reservations at all", fails=True),
    Case("dhcp.change_static_lease", {"mac": MAC, "ip": "192.168.1.21", "pool": "office"}, [], fails=True),
    Case("dhcp.delete_static_lease", {"mac": "aa:bb:cc:dd:ee:ff"}),
    Case("dhcp.delete_static_lease", {"mac": MAC, "pool": "guest"}),
    Case("dhcp.static_leases"),
    Case("dhcp.static_leases", {"pool": "guest"}),
    Case("dhcp.static_leases", {"pool": "office"}, [], fails=True),
    # dyndns
    Case("dyndns.hosts"),
    # http_service
    Case("http_service.current_user"),
    # scheduler
    Case("scheduler.complete_schedules"),
    Case("scheduler.complete_schedules", {"schedule_type": "ToD"}),
    Case("scheduler.device_schedule", {"mac": "aa:bb:cc:dd:ee:ff"}),
    Case("scheduler.enable_device_schedule", {"mac": "aa:bb:cc:dd:ee:ff"}),
    Case("scheduler.enable_device_schedule", {"mac": MAC, "enable": False}),
    Case("scheduler.enable_wifi_schedule", {}, [wifi_schedule(NIGHT), OK]),
    Case("scheduler.enable_wifi_schedule", {"enable": False}, [wifi_schedule(NIGHT, enable=True), OK]),
    Case("scheduler.enable_wifi_schedule", {"enable": False}, [wifi_schedule([]), OK], "no off periods"),
    Case("scheduler.enable_wifi_schedule", {}, [wifi_schedule([])], "no off periods", fails=True),
    Case("scheduler.enable_wifi_schedule", {}, [NO_SCHEDULE], "no schedule", fails=True),
    Case("scheduler.override_device_schedule", {"mac": "aa:bb:cc:dd:ee:ff", "access": "allow"}, [schedule(value="Disable"), OK, OK]),
    Case("scheduler.override_device_schedule", {"mac": MAC, "access": "block", "until_next_change": True}, [schedule(), OK, OK]),
    Case(
        "scheduler.override_device_schedule",
        {"mac": MAC, "access": "schedule"},
        [schedule(enable=False, override="Enable"), OK, OK],
        "schedule off",
    ),
    Case("scheduler.override_device_schedule", {"mac": MAC, "access": "pause"}, [], fails=True),
    Case("scheduler.override_device_schedule", {"mac": MAC, "access": "schedule", "until_next_change": True}, [], fails=True),
    Case("scheduler.override_device_schedule", {"mac": MAC, "access": "allow"}, [NO_SCHEDULE], "no schedule", fails=True),
    Case("scheduler.override_device_schedule", {"mac": MAC, "access": "allow"}, [schedule(enable=False)], "schedule off", fails=True),
    Case("scheduler.remove_device_schedule", {"mac": "aa:bb:cc:dd:ee:ff"}, [schedule(), OK, OK], "with a schedule"),
    Case("scheduler.remove_device_schedule", {"mac": MAC}, [NO_SCHEDULE, OK], "without a schedule"),
    Case("scheduler.remove_wifi_schedule", {}, [wifi_schedule(NIGHT, enable=True), OK, OK], "with a schedule"),
    Case("scheduler.remove_wifi_schedule", {}, [NO_SCHEDULE, OK], "without a schedule"),
    Case(
        "scheduler.set_device_schedule",
        {
            "mac": "aa:bb:cc:dd:ee:ff",
            "blocked_periods": [{"begin": "Sun 21:00", "end": "Mon 07:00"}, {"begin": "Mon 21:00", "end": "Tue 07:00"}],
        },
        note="across Sunday midnight",
    ),
    Case("scheduler.set_device_schedule", {"mac": MAC, "blocked_periods": [{"begin": 0, "end": WEEK}]}, note="all week, in seconds"),
    Case(
        "scheduler.set_device_schedule",
        {
            "mac": MAC,
            "blocked_periods": [
                {"begin": "Tuesday 22:00", "end": "Wed 01:00"},
                {"begin": "tue 20:00", "end": "Tue 23:00"},
                {"begin": "Wed 01:00", "end": "Wed 02:30"},
                {"begin": "Sat 9:30", "end": "Sat 9:30"},
                {"begin": "Sun 23:00", "end": "Sun 24:00"},
                {"begin": "3600", "end": 7200},
            ],
        },
        note="overlapping, touching and empty periods",
    ),
    Case("scheduler.set_device_schedule", {"mac": MAC, "blocked_periods": [], "enable": False}),
    Case("scheduler.set_device_schedule", {"mac": MAC, "blocked_periods": [{"begin": "Mon 7am", "end": "Mon 09:00"}]}, [], fails=True),
    Case("scheduler.set_device_schedule", {"mac": MAC, "blocked_periods": [{"begin": "Mon 22:00", "end": "Mon 24:01"}]}, [], fails=True),
    Case("scheduler.set_device_schedule", {"mac": MAC, "blocked_periods": [{"begin": "Fri 12:60", "end": "Fri 13:00"}]}, [], fails=True),
    Case("scheduler.set_device_schedule", {"mac": MAC, "blocked_periods": [{"begin": 0, "end": WEEK + 1}]}, [], fails=True),
    Case("scheduler.set_device_schedule", {"mac": "AA:BB:CC:DD:EE", "blocked_periods": []}, [], fails=True),
    Case(
        "scheduler.set_wifi_schedule",
        {"off_periods": [{"begin": "Mon 01:00", "end": "Mon 06:00"}, {"begin": "Tue 01:00", "end": "Tue 06:00"}]},
    ),
    Case("scheduler.set_wifi_schedule", {"off_periods": [{"begin": "Sat 23:00", "end": "Mon 06:00"}], "enable": False}),
    Case("scheduler.set_wifi_schedule", {"off_periods": []}, note="saved turned off"),
    Case("scheduler.set_wifi_schedule", {"off_periods": [{"begin": "Mon 00:00", "end": "Sun 24:00"}]}, [], fails=True),
    Case("scheduler.wifi_schedule"),
    # temperature
    Case("temperature.sensor"),
    # mst
    Case("mst.config", {"id": "aabbccddeeff"}),
    Case("mst.delete", {"mac": "aa:bb:cc:dd:ee:ff"}),
    Case("mst.get"),
    Case("mst.set", {"mac": "aa:bb:cc:dd:ee:ff", "minutes_per_day": 120}),
    Case("mst.set", {"mac": MAC, "allowed_time": {"Sat": 240, "sunday": 300}}),
    Case("mst.set", {"mac": MAC, "minutes_per_day": 60, "allowed_time": {"Sat": 180}}),
    Case("mst.set", {"mac": MAC}),
    Case("mst.set", {"mac": MAC, "enable": False}),
    Case("mst.set", {"mac": MAC, "allowed_time": {"Funday": 60}}, [], fails=True),
    Case("mst.set", {"mac": MAC, "minutes_per_day": 1441}, [], fails=True),
    Case("mst.set", {"mac": MAC, "allowed_time": {"Mon": -1}}, [], fails=True),
    Case("mst.stats", {"id": "aabbccddeeff"}),
    Case("mst.status"),
    # speedtest
    Case("speedtest.start"),
    Case("speedtest.start", {"wait_for_lan_result": True}),
    Case("speedtest.status"),
]

# ── The fake router ───────────────────────────────────────────────────


class ScriptExhausted(BaseException):
    """The script has no answer left. Not an Exception, so methods that clean up after errors don't catch it."""


class Recorder:
    """Stands in for pyinternetbox's SessionManager: answers from a script and records every request."""

    def __init__(self, answers: list | None) -> None:
        self.script = None if answers is None else list(answers)
        self.calls: list[dict] = []
        self.given: list = []
        # The thread pool task running now (SerialExecutor), and how many have started.
        self.task: int | None = None
        self.tasks = 0

    def post(self, endpoint: str, data: dict | None = None, auth_required: bool = True, *, timeout: object = None) -> str:
        # How long to wait isn't part of the request: the app's tests check the scan's own (WiFi.scanTimeout).
        self._record({"verb": "POST", "path": endpoint, "body": json.loads(json.dumps(data)), "auth": auth_required})
        return self._answer(endpoint)

    def get(self, endpoint: str | None = None, auth_required: bool = True) -> str:
        raise AssertionError(f"GET {endpoint}: golden-requests.json has no form for plain GET requests (02, Testing)")

    def download(self, endpoint: str) -> str:
        self._record({"verb": "GET", "path": endpoint})
        return self._answer(endpoint)

    def upload(self, endpoint: str, field: str, filename: str, content: bytes) -> str:
        digest = hashlib.sha256(content).hexdigest()
        self._record({"verb": "UPLOAD", "path": endpoint, "field": field, "filename": filename, "sha256": digest})
        return self._answer(endpoint)

    def _record(self, call: dict) -> None:
        self.calls.append(call if self.task is None else {**call, "task": self.task})

    def _answer(self, endpoint: str) -> str:
        if self.script is None:
            answer: object = OK
        elif self.script:
            answer = self.script.pop(0)
        else:
            raise ScriptExhausted(f"no answer for request {len(self.calls)} ({endpoint})")
        if isinstance(answer, Failure):
            body = answer.body if isinstance(answer.body, str) else json.dumps(answer.body, sort_keys=True)
            self.given.append({"http_status": answer.http_status, "body": body})
            _raise_http_error(endpoint, answer.http_status, body)
        text = answer if isinstance(answer, str) else json.dumps(answer, sort_keys=True)
        self.given.append(text)
        return text


class SerialExecutor:
    """Stands in for ThreadPoolExecutor: runs each task as it's started, so the answers are given in a known order, and
    marks its requests with the task's number. Like a thread pool, it keeps a task's error for its result()."""

    def __init__(self, recorder: Recorder) -> None:
        self.recorder = recorder

    def __call__(self, max_workers: int | None = None) -> SerialExecutor:
        if max_workers is not None and max_workers <= 0:
            raise ValueError("max_workers must be greater than 0")
        return self

    def __enter__(self) -> SerialExecutor:
        return self

    def __exit__(self, *exc_info: object) -> None:
        pass

    def submit(self, function, /, *args, **kwargs) -> Future:
        future: Future = Future()
        self.recorder.task, self.recorder.tasks = self.recorder.tasks, self.recorder.tasks + 1
        try:
            future.set_result(function(*args, **kwargs))
        except BaseException as exc:
            future.set_exception(exc)
        finally:
            self.recorder.task = None
        return future


def thread_pools() -> list[str]:
    """pyinternetbox's modules that start thread pools, e.g. wifi for set_network."""
    return [
        name for name, module in sys.modules.items() if name.startswith("internetbox_client.") and hasattr(module, "ThreadPoolExecutor")
    ]


def _raise_http_error(endpoint: str, status: int, body: str) -> None:
    """Raise what SessionManager raises for an HTTP error, with the router's reasons."""
    response = requests.Response()
    response.status_code = status
    response._content = body.encode()
    response.url = f"https://internetbox.swisscom.ch{endpoint}"
    try:
        response.raise_for_status()
    except requests.HTTPError as exc:
        if reasons := _router_errors(response):
            raise requests.HTTPError(f"{exc}\nRouter says: {reasons}", response=response) from None
        raise


def label(case: Case) -> str:
    def shown(name: str, value: object) -> str:
        return f"<{len(base64.b64decode(value))} bytes>" if name == "file_base64" else repr(value)

    arguments = ", ".join(f"{name}={shown(name, value)}" for name, value in case.arguments.items())
    return f"{case.function}({arguments})" + (f": {case.note}" if case.note else "")


def run(case: Case, resources: dict) -> tuple[dict, list[str]]:
    """The case as golden-requests.json has it, and what's wrong with it."""
    group, method = case.function.split(".")
    recorder = Recorder(case.answers)
    resource = type(resources[group])(session_manager=recorder)
    arguments = dict(case.arguments)
    problems, error = [], None
    with tempfile.TemporaryDirectory() as directory, patch("time.sleep"), ExitStack() as patches:
        for module in thread_pools():
            patches.enter_context(patch(f"{module}.ThreadPoolExecutor", SerialExecutor(recorder)))
        path = None
        if "file_base64" in arguments:
            # Python's file paths are the file's bytes in Swift (02, The API groups).
            path = Path(directory, "internetbox.cfg")
            path.write_bytes(base64.b64decode(arguments.pop("file_base64")))
            arguments["path"] = str(path)
        try:
            getattr(resource, method)(**arguments)
        except (ValueError, requests.HTTPError) as exc:
            error = str(exc).replace(str(path), path.name) if path else str(exc)
        except ScriptExhausted as exc:
            problems.append(f"{label(case)}: {exc}")
    if case.fails and error is None:
        problems.append(f"{label(case)}: expected an error, got none")
    if not case.fails and error is not None:
        problems.append(f"{label(case)}: {error}")
    if recorder.script:
        problems.append(f"{label(case)}: {len(recorder.script)} answers left over")
    result = {
        "case": label(case),
        "group": group,
        "method": method,
        "arguments": case.arguments,
        "answers": recorder.given,
        "calls": recorder.calls,
        "error": error,
    }
    return result, problems


def commit() -> str:
    """pyinternetbox's commit, which CI checks out to run this script again."""
    checkout = Path(internetbox_client.__file__).resolve().parent.parent
    result = subprocess.run(["git", "rev-parse", "HEAD"], cwd=checkout, capture_output=True, text=True, check=False)
    if result.returncode != 0:
        sys.exit(f"{checkout} isn't a git checkout: CI needs pyinternetbox's commit.")
    status = subprocess.run(["git", "status", "--porcelain"], cwd=checkout, capture_output=True, text=True, check=False)
    if status.stdout.strip():
        print(f"Warning: {checkout} has uncommitted changes; CI checks against commit {result.stdout.strip()}.", file=sys.stderr)
    return result.stdout.strip()


def main() -> None:
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("output", type=Path, nargs="?", default=OUTPUT, help="the file to write (default: %(default)s)")
    args = parser.parse_args()

    methods = catalog.introspect()
    catalog.check(methods)
    order = {catalog.key(o): index for index, o in enumerate(methods)}
    in_app = {name for name in order if catalog.MAP[name][0] != catalog.L}
    covered = {case.function for case in CASES}
    problems = [f"{name} is in the app but has no case" for name in sorted(in_app - covered)]
    problems += [f"{name} has cases but isn't in the app (05)" for name in sorted(covered - in_app)]
    labels = [label(case) for case in CASES]
    problems += [f"Two cases are called {name}" for name in sorted({name for name in labels if labels.count(name) > 1})]
    if problems:
        sys.exit("\n".join(problems))

    resources = vars(InternetBoxClient(hostname="https://internetbox.swisscom.ch", password="unused"))
    cases = []
    for case in sorted(CASES, key=lambda case: order[case.function]):
        result, found = run(case, resources)
        cases.append(result)
        problems += found
    if problems:
        sys.exit("\n".join(problems))

    document = {"pyinternetbox": commit(), "cases": cases}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(document, indent=1, ensure_ascii=False) + "\n")
    print(f"{len(cases)} cases for {len(covered)} functions. Written to {args.output}")


if __name__ == "__main__":
    main()

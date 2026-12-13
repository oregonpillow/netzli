"""Generate docs/05-feature-catalog.md, the list of pyinternetbox's functions and where the app uses them, and the
app's FunctionCatalog.swift, the same list for the code.

It reads every public method of pyinternetbox's resource groups: its signature, its @write or @disruptive label,
@secret_result, auth_required=False, the endpoints named in its source, and its question in utils/confirmations.py.
Then it joins them with MAP below, which says where each function goes in the app. It stops when a method is missing
from MAP, or MAP names one that doesn't exist, so new functions can't be missed.

Run it in pyinternetbox's environment, with a pyinternetbox checkout next to this repository:

    cd ../pyinternetbox
    uv run python ../netzli/tools/gen_feature_catalog.py ../netzli/docs/05-feature-catalog.md

It also writes Packages/InternetBoxKit/Sources/InternetBoxKit/Generated/FunctionCatalog.swift (--swift PATH to write it
elsewhere). --json PATH also writes the raw method list, e.g. for checking a change.
"""

from __future__ import annotations

import argparse
import inspect
import json
import re
import subprocess
import sys
from collections import Counter
from importlib.metadata import PackageNotFoundError, version
from pathlib import Path

import internetbox_client
from internetbox_client.client import InternetBoxClient
from internetbox_client.utils.confirmations import QUESTIONS
from internetbox_client.utils.labels import action, has_secret_result

E, A, I, L = "Everyday", "Advanced", "Internal", "Left out"  # noqa: E741
TIERS = (E, A, I, L)

SWIFT_CATALOG = Path(__file__).resolve().parent.parent / "Packages/InternetBoxKit/Sources/InternetBoxKit/Generated/FunctionCatalog.swift"

# Where each function goes in the app. "group.method": (tier, screen, note). Tiers: see "Columns" in the output.
# Screens are named as in docs/01-product-spec.md; "—" means none of its own. Left-out functions have no screen or note.
# fmt: off
MAP = {
    # devices
    "devices.block": (E, "Device", 'The "Block internet" switch (01). Port the logic in devices.py: a device without a schedule gets one that blocks all week; one with a schedule follows it again. Its time limit is turned on too, and created without a limit (1440 minutes a day) if it has none.'),
    "devices.unblock": (E, "Device", "Turns the schedule and time limit off, but keeps them."),
    "devices.clear_traffic_history": (L, "—", ""),
    "devices.get": (I, "—", "130 KB for 25 devices. Source of the Bandwidth usage totals (day/week/month). Use filtered expressions."),
    "devices.info": (E, "Home, Router", "No password needed. Model, firmware, serial number, uptime."),
    "devices.memory_status": (I, "Router health", "Live RAM comes from the sysinfo event instead (see 04)."),
    "devices.network_xt": (I, "Live", "Internet traffic history: 100 samples, one every 10 s."),
    "devices.remove": (E, "Device", '"Forget device", offline devices only. Also deletes its fixed IP, on the home network and the guest Wi-Fi, its schedule and its time limit; say so.'),
    "devices.remove_dns_name": (L, "—", ""),
    "devices.rename": (E, "Device", ""),
    "devices.reset_name": (L, "—", ""),
    "devices.reset_traffic_counters": (L, "—", ""),
    "devices.set_dns_name": (L, "—", ""),
    "devices.set_type": (E, "Device", "Icon picker. Offer DEVICE_TYPES from devices.py, with SF Symbols."),
    "devices.summary": (E, "Devices", "The main device list. Built on the client from devices.get(\"lan and not self\"). In Swift it returns typed values (interface, band), not pyinternetbox's English text (02)."),
    "devices.topology": (L, "—", ""),
    "devices.usb": (L, "—", ""),
    "devices.wake_on_lan": (E, "Device", ""),
    # sysbus
    "sysbus.gpio": (L, "—", ""),
    "sysbus.mibs": (I, "Internet", "Tells fibre (gpon) and DSL lines apart, for the capability check."),
    "sysbus.multipath_tcp": (L, "—", ""),
    "sysbus.nemo_has_flag": (L, "—", ""),
    "sysbus.net_dev_stats": (I, "Live", "Live counters for veip0, bridge and Wi-Fi access points (wl0, wl1, wlguest2…). Ethernet ports are refused: Permission denied."),
    "sysbus.netmaster": (L, "—", ""),
    "sysbus.time": (I, "Live", "The router's clock: the offset between the router's and the phone's time on live charts (04)."),
    "sysbus.time_status": (L, "—", ""),
    "sysbus.veip": (E, "Internet", "Fibre: optical power (SignalRxPower is in thousandths of a dBm) and line rates."),
    "sysbus.veip_mibs": (L, "—", ""),
    "mitigation.status": (I, "Router health", "Thermal mitigation: one sign for \"Hot\" (08, Q7)."),
    # nmc
    "nmc.backup": (A, "Router > Backups", "Secret: the file holds passwords. Behind Face ID. Saved in Files."),
    "nmc.backup_to_swisscom": (L, "—", ""),
    "nmc.bdd": (L, "—", ""),
    "nmc.delete_static_route": (L, "—", ""),
    "nmc.ip_conflicts": (E, "Home (alerts)", "No password needed. Show as an alert when not empty."),
    "nmc.lan_ip": (E, "Network", "The router's address and the DHCP range. Read only: changing them is left out on purpose. Also read after login, for the router's home address (02 › *Discovery*)."),
    "nmc.line_disconnections": (L, "—", ""),
    "nmc.network_config": (L, "—", ""),
    "nmc.orientation": (L, "—", ""),
    "nmc.phonebook_backup": (L, "—", ""),
    "nmc.reboot": (E, "Router", 'Send the reason "Netzli" (the web UI sends "WebUI"). Afterwards, show a "Restarting…" screen that checks DeviceInfo:get until the router answers again.'),
    "nmc.reboot_history": (I, "Home (alerts), Router", "Why the router last started, e.g. after a power cut: for Home's alert, the Router screen and the restart alert (06)."),
    "nmc.reboot_info": (E, "Router", "Boot counter."),
    "nmc.restore": (A, "Router > Backups", "File picker. Upload as multipart (see 03). The router then restarts."),
    "nmc.set_static_route": (L, "—", ""),
    "nmc.static_routes": (L, "—", ""),
    "nmc.status": (I, "Home", "No password needed. ActiveWANInterface."),
    "nmc.wan_mtu": (L, "—", ""),
    "nmc.wan_status": (E, "Home, Internet", "details=True: public IPv4 and IPv6, gateway and DNS. Without a session, only the basics."),
    # voice / phone
    "voice.call_list": (L, "—", ""),
    "voice.clear_call_list": (L, "—", ""),
    "voice.delete_call": (L, "—", ""),
    "voice.groups": (L, "—", ""),
    "voice.handsets": (L, "—", ""),
    "voice.sip_extensions_status": (L, "—", ""),
    "voice.status": (L, "—", ""),
    "voice.trunks": (L, "—", ""),
    "password_recovery.status": (L, "—", ""),
    # dns
    "dns.cache": (L, "—", ""),
    "dns.flush_cache": (L, "—", ""),
    "dns.metrics": (L, "—", ""),
    "dns.mode": (L, "—", ""),
    "dns.set_cache_enabled": (L, "—", ""),
    "dns.set_device_servers": (A, "Network > DNS", 'E.g. a Pi-hole. Up to 2 addresses; [] means "the router".'),
    "dns.set_device_servers_ipv6": (A, "Network > DNS", ""),
    "dns.set_upstream_servers": (L, "—", ""),
    "dns.settings": (L, "—", ""),
    "dns.status": (L, "—", ""),
    "dns.user": (A, "Network > DNS", ""),
    "dns.user_ipv6": (A, "Network > DNS", ""),
    # wifi
    "wifi.activation_timer": (
        E,
        "Wi-Fi > Guest",
        'How long the guest Wi-Fi stays on: "Turns off: After 3 hours". The seconds left: the timer counts down (03 › Quirks to keep).',
    ),
    "wifi.association_counts": (L, "—", ""),
    "wifi.guest": (E, "Wi-Fi > Guest", ""),
    "wifi.guest_mibs": (L, "—", ""),
    "wifi.latest_power": (L, "—", ""),
    "wifi.per_antenna_rssi": (L, "—", ""),
    "wifi.power": (L, "—", ""),
    "wifi.radio": (A, "Live, Wi-Fi, Wi-Fi > Radio", "Channel, load, interference and noise: poll every 15 s on the radio screen, 30 s on Gentle. By the radio's name, e.g. wifi0_bcm on an Internet Box 4, rad6g0 on a 5 Pro."),
    "wifi.scan": (A, "Wi-Fi > Nearby networks", "Labelled write, but it only scans: no confirmation needed. Waits up to 2 minutes: 6 GHz takes 38 s on an Internet Box 5 Pro."),
    "wifi.search_channel": (A, "Wi-Fi > Radio", ""),
    "wifi.set_band_enabled": (A, "Wi-Fi > Radio", "A switch on the band's own screen (owner). Turning a band off asks first."),
    "wifi.set_channel": (A, "Wi-Fi > Radio", "Only offer the channels and widths in wifi.py (_5GHZ_CHANNELS, _BANDWIDTHS). 6 GHz: the radio's PossibleChannels."),
    "wifi.set_device_steering": (L, "—", ""),
    "wifi.set_enabled": (E, "Wi-Fi", 'Warn if this iPhone is on that Wi-Fi: "This iPhone will lose its connection to the router."'),
    "wifi.set_guest_enabled": (E, "Wi-Fi > Guest", "Turning it on asks how long first: 1 hour, 4 hours, 1 day, or until it's turned off (01 › Wi-Fi). Refused while Wi-Fi is off, as the router would turn all of Wi-Fi on with it: the switch is off then."),
    "wifi.set_guest_network": (E, "Wi-Fi > Guest", "Name and password only: the guest network can't be hidden. Same validation as wifi.py: _check_ssid, _check_password, different from the main network."),
    "wifi.set_network": (E, "Wi-Fi", "Port _check_changes, and the rule that bands with the same name need the same password. On a router without 6 GHz Wi-Fi of its own, 5 GHz's settings also go to 6 GHz (_copy_to_6ghz). Saves all bands at once, like the web UI: a device on one band may lose its connection as soon as that band changes."),
    "wifi.set_standard": (L, "—", ""),
    "wifi.set_steering_enabled": (A, "Wi-Fi", "Turning it on needs the same name and password on 2.4 and 5 GHz."),
    "wifi.set_wlan_box_sync": (L, "—", ""),
    "wifi.set_wps_enabled": (L, "—", ""),
    "wifi.spectrum_info": (L, "—", ""),
    "wifi.ssid": (I, "Wi-Fi", "6 GHz entries (WLAN-Boxes)."),
    "wifi.start_wps_pairing": (L, "—", ""),
    "wifi.station_stats": (I, "Live, Device", "Live data for each Wi-Fi device: traffic counters, link rates, signal, standard. Counts from the router's side: Tx = the device's download. Takes an access point's number (`wl<n>`) or its name, e.g. \"wlguest2\". Live reads every access point, the guest ones too (04 › Guest Wi-Fi)."),
    "wifi.status": (I, "Wi-Fi", "Enable and ConfigurationMode, and TempEnable on an Internet Box 5 Pro, which answers only Status without the password."),
    "wifi.steering": (A, "Wi-Fi", ""),
    "wifi.steering_exception_list": (L, "—", ""),
    "wifi.steering_log": (L, "—", ""),
    "wifi.steering_master_config": (L, "—", ""),
    "wifi.steering_operating_standards": (L, "—", ""),
    "wifi.steering_radio": (L, "—", ""),
    "wifi.stop_wps_pairing": (L, "—", ""),
    "wifi.summary": (E, "Wi-Fi", 'Names, passwords (shown after Face ID), channels, device counts. Plus "Share" with a Wi-Fi QR code. Built on wifi._access_points(), which the capability check uses too (02).'),
    # lan
    "lan.ethernet_port": (E, "Live > Ports", "Link speed and duplex, and the devices behind the port (LLinks)."),
    "lan.ipv4_network": (L, "—", ""),
    "lan.ipv6_configuration": (L, "—", ""),
    "lan.mac": (L, "—", ""),
    "lan.mac_lookup": (L, "—", ""),
    "lan.mibs": (L, "—", ""),
    "lan.parameters": (L, "—", ""),
    # events
    "events.device_network": (I, "Live", ""),
    "events.ethernet_ports": (I, "Live", ""),
    "events.handler": (L, "—", ""),
    "events.log": (I, "Live", "getEventLog type \"network\": history for a Wi-Fi device (100 samples, every 15 s) or a port ETH0 to ETH4 (72 samples, every 15 s)."),
    "events.open_channel": (I, "Live", "CPU, sysinfo and device events (see 04)."),
    "events.poll": (I, "Live", "Long polling: answers at once if there are events, otherwise after about 10 s. Poll again at once: the router closes a channel that isn't polled for more than about 8 s. Its own timeout, outside the limit of 3 requests (02)."),
    "events.service": (L, "—", ""),
    "events.subscribe": (I, "Live", ""),
    "events.unsubscribe": (I, "Live", ""),
    # wwan
    "wwan.device": (L, "—", ""),
    "wwan.device_results": (L, "—", ""),
    "wwan.mibs": (L, "—", ""),
    "wwan.status": (L, "—", ""),
    "static.settings": (L, "—", ""),
    "static.translations": (L, "—", ""),
    # wireguard
    "wireguard.add_client": (E, "Remote access", "Shows the configuration as a QR code, or shares it as a .conf file to the WireGuard app. Secret: the router doesn't keep the private key, so the app keeps the configuration in the Keychain, on this iPhone only, to show it again on the VPN device's screen."),
    "wireguard.app_status": (I, "Remote access", "Whether WireGuard is available."),
    "wireguard.client_status": (E, "Remote access", "Connected, and data sent and received."),
    "wireguard.clients": (E, "Remote access", ""),
    "wireguard.delete_client": (E, "Remote access", ""),
    "wireguard.server_status": (E, "Remote access", ""),
    "wireguard.set_client": (E, "Remote access", 'On or off, and "Can reach devices at home" (intranet access).'),
    "wireguard.set_enabled": (L, "—", ""),
    "wireguard.set_server_enabled": (E, "Remote access", "Turning it on is refused while a port forwarding rule that's on sends the VPN's UDP port (ListenPort) to a device (08 › H23): the switch offers to turn the rule off first (01 › Remote access)."),
    # firewall
    "firewall.custom_policy": (L, "—", ""),
    "firewall.custom_rule": (L, "—", ""),
    "firewall.custom_rules": (L, "—", ""),
    "firewall.delete_all_port_forwarding": (L, "—", ""),
    "firewall.delete_custom_rule": (L, "—", ""),
    "firewall.delete_dmz": (A, "Security > DMZ", "Choosing no device. Doesn't ask."),
    "firewall.delete_ipv6_pinhole": (L, "—", ""),
    "firewall.delete_port_forwarding": (A, "Security > Port forwarding, Device", "Asks first, naming the port and the device."),
    "firewall.delete_protocol_forwarding": (L, "—", ""),
    "firewall.dmz": (A, "Security > DMZ, Home (alerts)", "Home shows an alert while a device is exposed."),
    "firewall.enable_custom_rule": (L, "—", ""),
    "firewall.enable_port_forwarding": (A, "Security > Port forwarding, Device, Remote access", "Each rule's switch, which keeps the rest of the rule. Turning on the VPN offers to turn off a rule for its port first, also without Advanced mode (01 › Remote access). Refuses a rule that would take the VPN's port while the VPN is on: turning it on offers to turn the VPN off first."),
    "firewall.ipv6_level": (A, "Security", "The firewall's mode shows by this level, as on the router's web page (03)."),
    "firewall.ipv6_pinholes": (L, "—", ""),
    "firewall.level": (A, "Security", 'Show "Custom" if the router is set to it: custom rules are left out, so point to the router\'s web page.'),
    "firewall.port_forwarding": (A, "Security > Port forwarding, Device, Remote access", "Also shown on the target device's screen. Remote access reads it for the VPN's port, also without Advanced mode (01 › Remote access)."),
    "firewall.protocol_forwarding": (L, "—", ""),
    "firewall.respond_to_ping": (L, "—", ""),
    "firewall.set_custom_policy": (L, "—", ""),
    "firewall.set_custom_rule": (L, "—", ""),
    "firewall.set_dmz": (A, "Security > DMZ", 'Pick the device from a list, as for port forwarding. Asks first: "Expose “Raspberry Pi” to the internet? It then gets every connection from the internet that no rule forwards."'),
    "firewall.set_ipv6_level": (A, "Security", "From the same picker as `firewall.set_level`, after it."),
    "firewall.set_ipv6_pinhole": (L, "—", ""),
    "firewall.set_level": (A, "Security", "One picker for both levels, as on the router's web page: Off (Low, and Off for IPv6), Standard (Medium) and Strict (High). Not Custom: custom rules are left out (01 › Security (A))."),
    "firewall.set_port_forwarding": (A, "Security > Port forwarding, Device", "Pick the device from a list, not by IP address. Suggest a fixed IP first, like the MCP tool does. Refuses a rule that would take the VPN's port while the VPN is on: saving it offers to turn the VPN off first (01 › Security (A))."),
    "firewall.set_protocol_forwarding": (L, "—", ""),
    "firewall.set_respond_to_ping": (L, "—", ""),
    "firewall.set_upnp_enabled": (A, "Security", "Doesn't ask."),
    "firewall.status": (A, "Security, Home (alerts)", "Shows the UPnP setting. Home shows an alert while UPnP is on."),
    "firewall.upnp_description": (L, "—", ""),
    # security
    "security.home_security_status": (L, "—", ""),
    "security.package_management_status": (L, "—", ""),
    "security.user_exposure_status": (L, "—", ""),
    # debug
    "debug.save_log_file": (L, "—", ""),
    "debug.save_wifi_logs": (L, "—", ""),
    "debug.status": (L, "—", ""),
    "debug.wifi_driver_stats": (L, "—", ""),
    # led
    "led.morse_code": (L, "—", ""),
    "led.nmc_status": (L, "—", ""),
    "led.party_time": (L, "—", ""),
    "led.set": (E, "Router > Lights", "Brightness for each light. A good Shortcuts action: dim the lights at night."),
    "led.status": (E, "Router > Lights", ""),
    # dect
    "dect.base_state": (L, "—", ""),
    "dect.dspg": (L, "—", ""),
    "dect.name": (L, "—", ""),
    "dect.nemo_state": (L, "—", ""),
    "dect.pairing_status": (L, "—", ""),
    "dect.pin": (L, "—", ""),
    "dect.radio_state": (L, "—", ""),
    "dect.rfpi": (L, "—", ""),
    "dect.ringtone": (L, "—", ""),
    "dect.standard_version": (L, "—", ""),
    "dect.version": (L, "—", ""),
    # dhcp
    "dhcp.add_static_lease": (E, "Device", '"Always use the same IP address" on the device screen, on the network the device is on: home, or guest (10.128.0.0/16). The device gets it when it next connects. The router refuses a second address for a device that has one ("Lease is already static"): change_static_lease changes it.'),
    "dhcp.change_static_lease": (E, "Device", "Tapping the fixed IP address opens the same sheet, to change it. The router changes it in place; the device gets it when it next connects."),
    "dhcp.delete_static_lease": (E, "Device, Network", ""),
    "dhcp.ipv6_prefix_information": (L, "—", ""),
    "dhcp.ipv6_prefix_leases": (L, "—", ""),
    "dhcp.ipv6_server_status": (L, "—", ""),
    "dhcp.leases": (L, "—", ""),
    "dhcp.server_pool": (L, "—", ""),
    "dhcp.static_leases": (E, "Device, Network", "Pools: default and guest. Network lists both."),
    "dhcp.stats": (L, "—", ""),
    # dyndns
    "dyndns.delete_host": (L, "—", ""),
    "dyndns.global_enable": (L, "—", ""),
    "dyndns.hosts": (I, "Remote access", "Suggested as the endpoint when adding a VPN device."),
    "dyndns.services": (L, "—", ""),
    "dyndns.set_enabled": (L, "—", ""),
    "dyndns.set_host": (L, "—", ""),
    "carddav.status": (L, "—", ""),
    "genlog.next_logs": (L, "—", ""),
    "genlog.read_logs": (L, "—", ""),
    "http_service.current_user": (I, "—", "Can check the account's groups after login."),
    "history.backup_entries": (L, "—", ""),
    "history.upgrade_entries": (L, "—", ""),
    # phonebook
    "phonebook.add_contact": (L, "—", ""),
    "phonebook.all_contacts": (L, "—", ""),
    "phonebook.delete_contact": (L, "—", ""),
    "phonebook.get_contact": (L, "—", ""),
    "phonebook.modify_contact": (L, "—", ""),
    # power management
    "power_management.profiles": (L, "—", ""),
    "power_management.set_wifi_6ghz_power_saving": (L, "—", ""),
    # scheduler
    "scheduler.complete_schedules": (I, "Devices, Internet blocking, Home", 'type "ToD": every device\'s schedule in one call: on or off ("enable"), blocked now ("value": "Disable"), overrides. The source of "blocked" in the device list (01).'),
    "scheduler.device_schedule": (E, "Device > Schedule", ""),
    "scheduler.enable_device_schedule": (I, "Device > Schedule", "devices.block and devices.unblock use it, and remove_device_schedule turns the schedule off with it first. *Block internet* is the device's one switch (08)."),
    "scheduler.override_device_schedule": (E, "Device > Schedule", '"Allow until the schedule next blocks" or "Block until the schedule next allows": until_next_change=True, so they end by themselves. "Follow the schedule" is access "schedule", without until_next_change (01). The web UI doesn\'t have this.'),
    "scheduler.remove_device_schedule": (E, "Device > Schedule", ""),
    "scheduler.set_device_schedule": (E, "Device > Schedule", "Week editor. Times are seconds since Monday 00:00; periods across Sunday midnight are split (see 03)."),
    "scheduler.enable_wifi_schedule": (E, "Wi-Fi > Schedule", ""),
    "scheduler.remove_wifi_schedule": (E, "Wi-Fi > Schedule", ""),
    "scheduler.set_wifi_schedule": (E, "Wi-Fi > Schedule", "The same week editor as for devices, without *All week*: it refuses Wi-Fi off all week."),
    "scheduler.wifi_schedule": (E, "Wi-Fi", "E.g. \"Wi-Fi is off every night 00:00 to 06:00\"."),
    "temperature.sensor": (E, "Router health", "Poll every 30 s while it's on screen."),
    # mst
    "mst.config": (I, "Device > Time limit", ""),
    "mst.delete": (E, "Device > Time limit", ""),
    "mst.get": (I, "Internet blocking", "Only the IDs of the time limits: the lower-case MAC without separators. mst.config and mst.stats give each one's details; for an ID that isn't listed they answer 404."),
    "mst.set": (E, "Device > Time limit", "Minutes for every day, or for each day of the week. 1440 minutes every day means no limit: show it so."),
    "mst.stats": (E, "Device > Time limit", 'Today\'s use: "consumed" and "left", in minutes.'),
    "mst.status": (I, "Internet blocking", ""),
    # others
    "oops_tracker.oopses": (L, "—", ""),
    "oops_tracker.status": (L, "—", ""),
    "user_management.login_counters": (L, "—", ""),
    "user_management.user_log": (L, "—", ""),
    "vpn.servers_config": (L, "—", ""),
    "vpn.status": (L, "—", ""),
    "webui.release_notes": (L, "—", ""),
    "webui.status": (L, "—", ""),
    "speedtest.start": (E, "Home, Speed test", "Takes about 50 s and uses the whole connection. See server.py run_speed_test for the polling logic."),
    "speedtest.status": (E, "Speed test", "Poll every 1 s while a test runs. Nested JSON strings: decode them (helpers.decode_nested_json)."),
    "ap_services.info": (L, "—", ""),
}
# fmt: on

# When the question is asked, for the questions in utils/confirmations.py that aren't asked every time.
CONDITIONS = {
    ("wifi", "set_enabled"): "turning off",
    ("wifi", "set_guest_enabled"): "turning off",
    ("wifi", "set_steering_enabled"): "turning on",
    ("wifi", "set_band_enabled"): "turning off",
    ("scheduler", "set_wifi_schedule"): "on, with off periods",
    ("scheduler", "enable_wifi_schedule"): "turning on",
    ("wireguard", "set_server_enabled"): "turning off",
}

# The app's own wording, where pyinternetbox's question speaks of "this computer" or the phone line, or of what the app
# names otherwise, e.g. VPN devices. The app adds its own "This iPhone will lose its connection" warning instead
# (docs/01-product-spec.md, Safety).
# fmt: off
APP_QUESTIONS = {
    ("nmc", "reboot"): "Restart the router? Internet and Wi-Fi will be down for a few minutes.",
    ("nmc", "restore"): "Replace all settings with this backup? The router then restarts: internet and Wi-Fi will be down for a few minutes.",
    ("wifi", "set_enabled"): "Turn off all Wi-Fi networks? Every wireless device will lose its connection.",
    ("scheduler", "set_wifi_schedule"): "Turn Wi-Fi off on a schedule? During the off periods, every wireless device loses its connection.",
    ("scheduler", "enable_wifi_schedule"): "Turn on the Wi-Fi schedule? During its off periods, every wireless device loses its connection.",
    ("wireguard", "set_server_enabled"): "Turn off the VPN? VPN devices that are connected lose their connection.",
}
# fmt: on

# What the app reads again after each change, to show what the router says (01, Safety; 02, ChangeCoordinator).
# Every function in the app that changes something needs an entry. The functions named in backticks must be reads in
# the app; their arguments are those of the change, e.g. the same device or pool.
# fmt: off
READ_BACK = {
    "devices.block": "Read back: the schedule it returns, then `mst.get` and `mst.config(id)` for the time limit it turned on.",
    "devices.unblock": "Read back: the schedule it returns, then `mst.get`, and `mst.config(id)` if the device's ID is listed.",
    "devices.remove": "Read back: `devices.summary`, without the device.",
    "devices.rename": "Read back: `devices.summary`.",
    "devices.set_type": "Read back: `devices.summary`.",
    "devices.wake_on_lan": "Nothing to read back: the device shows as connected once it's awake.",
    "nmc.reboot": 'Read back: the "Restarting…" screen waits until `devices.info` answers again, then everything is read again.',
    "nmc.restore": 'Read back: the "Restarting…" screen waits until `devices.info` answers again, then everything is read again.',
    "dns.set_device_servers": "Read back: `dns.user`.",
    "dns.set_device_servers_ipv6": "Read back: `dns.user_ipv6`.",
    "wifi.scan": "Nothing to read back: it returns the scan and changes nothing.",
    "wifi.search_channel": "Read back: `wifi.radio(id)` of the band's radio.",
    "wifi.set_band_enabled": "Read back: `wifi.radio(id)` of the band's radio, and `wifi.summary`, whose networks show whether they're up.",
    "wifi.set_channel": "Read back: `wifi.radio(id)` of the band's radio, and `wifi.summary`, whose networks show their channel.",
    "wifi.set_enabled": "Read back: `wifi.status`.",
    "wifi.set_guest_enabled": "Read back: `wifi.guest` and `wifi.activation_timer`.",
    "wifi.set_guest_network": "Read back: `wifi.summary`.",
    "wifi.set_network": "Read back: `wifi.summary`.",
    "wifi.set_steering_enabled": "Read back: `wifi.steering`.",
    "wireguard.add_client": "Read back: `wireguard.clients`.",
    "wireguard.delete_client": "Read back: `wireguard.clients`, without the client.",
    "wireguard.set_client": "Read back: `wireguard.clients`.",
    "wireguard.set_server_enabled": "Read back: `wireguard.server_status`.",
    "firewall.delete_dmz": "Read back: `firewall.dmz`.",
    "firewall.set_dmz": "Read back: `firewall.dmz`.",
    "firewall.delete_port_forwarding": "Read back: `firewall.port_forwarding`, without the rule.",
    "firewall.enable_port_forwarding": "Read back: `firewall.port_forwarding`.",
    "firewall.set_port_forwarding": "Read back: `firewall.port_forwarding`.",
    "firewall.set_ipv6_level": "Read back: `firewall.ipv6_level`.",
    "firewall.set_level": "Read back: `firewall.level`.",
    "firewall.set_upnp_enabled": "Read back: `firewall.status`.",
    "led.set": "Read back: `led.status(type)` of the same light.",
    "dhcp.add_static_lease": "Read back: `dhcp.static_leases(pool)` of the same pool.",
    "dhcp.change_static_lease": "Read back: `dhcp.static_leases(pool)` of the same pool.",
    "dhcp.delete_static_lease": "Read back: `dhcp.static_leases(pool)` of the same pool, without the device.",
    "scheduler.enable_device_schedule": "Read back: `scheduler.device_schedule(mac)`.",
    "scheduler.override_device_schedule": "Read back: the schedule it returns.",
    "scheduler.remove_device_schedule": 'Read back: `scheduler.device_schedule(mac)`, which is now {"status": false}.',
    "scheduler.set_device_schedule": "Read back: `scheduler.device_schedule(mac)`.",
    "scheduler.enable_wifi_schedule": "Read back: `scheduler.wifi_schedule`.",
    "scheduler.remove_wifi_schedule": "Read back: `scheduler.wifi_schedule`.",
    "scheduler.set_wifi_schedule": "Read back: `scheduler.wifi_schedule`.",
    "mst.delete": "Read back: `mst.get`, without the device's ID (`mst.config` would answer 404).",
    "mst.set": "Read back: `mst.config(id)`.",
    "speedtest.start": "Read back: `speedtest.status`, every second until the test ends (03).",
}
# fmt: on
_FUNCTION = re.compile(r"`([a-z][a-z0-9_]*\.[a-z][a-z0-9_]*)[`(]")

ACTION_LABELS = {"read": "read", "write": "**write**", "disruptive": "**disruptive**"}

# Endpoints named in a method's source: "/sysbus/..." paths, and "service" + "method" pairs sent to /ws.
_SYSBUS = re.compile(r"""f?["'](/sysbus/[^"']+)["']""")
_WS = re.compile(r""""service":\s*f?"([^"]+)",\s*"method":\s*f?"([^"]+)\"""")


def introspect() -> list[dict]:
    """Every public method of every resource group: groups in the client's order, methods by name."""
    client = InternetBoxClient(hostname="https://internetbox.swisscom.ch", password="unused")  # doesn't connect
    methods = []
    for group, resource in vars(client).items():
        if group.startswith("_"):
            continue
        cls = type(resource)
        module = inspect.getmodule(cls)
        for name, function in sorted(vars(cls).items()):
            if name.startswith("_") or not inspect.isfunction(function):
                continue
            source = inspect.getsource(function)
            signature = inspect.signature(function)
            signature = signature.replace(parameters=list(signature.parameters.values())[1:])  # without self
            endpoints = set(_SYSBUS.findall(source)) | {f"{service}:{method}" for service, method in _WS.findall(source)}
            methods.append(
                {
                    "group": group,
                    "method": name,
                    "file": module.__name__.replace(".", "/") + ".py",
                    "sig": str(signature),
                    "params": [_parameter(parameter) for parameter in signature.parameters.values()],
                    "action": action(function),
                    "secret": has_secret_result(function),
                    "auth": "auth_required=False" not in source,
                    "confirm": (group, name) in QUESTIONS,
                    "endpoints": sorted(endpoints),
                    "summary": " ".join((inspect.getdoc(function) or "").split("\n\n")[0].split()),
                }
            )
    return methods


def _parameter(parameter: inspect.Parameter) -> dict:
    """A parameter's name, its type as Python writes it, and its default if it has one."""
    annotation = parameter.annotation
    if annotation is inspect.Parameter.empty:
        text = ""
    elif isinstance(annotation, str):
        text = annotation
    else:
        text = inspect.formatannotation(annotation)
    result = {"name": parameter.name, "type": text}
    if parameter.default is not inspect.Parameter.empty:
        result["default"] = parameter.default
    return result


def key(method: dict) -> str:
    return f"{method['group']}.{method['method']}"


def check(methods: list[dict]) -> None:
    names = {key(o) for o in methods}
    problems = []
    if missing := sorted(names - MAP.keys()):
        problems.append(f"missing from MAP, add them: {missing}")
    if extra := sorted(MAP.keys() - names):
        problems.append(f"in MAP but not in pyinternetbox, remove them: {extra}")
    if problems:
        sys.exit("\n".join(problems))
    if bad := sorted(k for k, (tier, _, _) in MAP.items() if tier not in TIERS):
        problems.append(f"unknown tier: {bad}")
    if noted := sorted(k for k, (tier, screen, note) in MAP.items() if tier == L and (screen != "—" or note)):
        problems.append(f"left out but with a screen or note: {noted}")
    if stale := sorted(f"{g}.{m}" for g, m in CONDITIONS if (g, m) not in QUESTIONS):
        problems.append(f"in CONDITIONS but without a question in utils/confirmations.py: {stale}")
    if unused := sorted(f"{g}.{m}" for g, m in CONDITIONS if MAP.get(f"{g}.{m}", (L,))[0] == L):
        problems.append(f"in CONDITIONS but left out of the app: {unused}")
    if stale := sorted(f"{g}.{m}" for g, m in APP_QUESTIONS if (g, m) not in QUESTIONS or MAP.get(f"{g}.{m}", (L,))[0] == L):
        problems.append(f"in APP_QUESTIONS but without a question, or left out of the app: {stale}")
    by_name = {key(o): o for o in methods}
    changes = {k for k, o in by_name.items() if o["action"] != "read" and MAP[k][0] != L}
    if missing := sorted(changes - READ_BACK.keys()):
        problems.append(f"change something but missing from READ_BACK, add them: {missing}")
    if extra := sorted(READ_BACK.keys() - changes):
        problems.append(f"in READ_BACK but not a change in the app, remove them: {extra}")
    reads = {k for k, o in by_name.items() if o["action"] == "read" and MAP[k][0] != L}
    if bad := sorted({name for text in READ_BACK.values() for name in _FUNCTION.findall(text)} - reads):
        problems.append(f"READ_BACK names functions that aren't reads in the app: {bad}")
    for (group, method), (_, ask) in QUESTIONS.items():
        if MAP[f"{group}.{method}"][0] != L and (problem := _check_condition(by_name[f"{group}.{method}"], ask)):
            problems.append(problem)
    if problems:
        sys.exit("\n".join(problems))


# How FunctionCatalog.swift says when to ask: as data where it's simple, as a named rule written by hand otherwise.
ASK_WHEN = {
    "always": ".always",
    "turning off": '.whenArgument("enable", is: false)',
    "turning on": '.whenArgument("enable", is: true)',
    "on, with off periods": ".rule(.onWithOffPeriods)",
}


def _condition(group: str, method: str) -> str:
    return CONDITIONS.get((group, method), "always")


def _check_condition(method: dict, ask) -> str | None:
    """Check that the condition's text says what pyinternetbox's question checks, by asking it with sample arguments."""
    name = key(method)
    condition = _condition(method["group"], method["method"])
    if condition not in ASK_WHEN:
        return f"{name}: no Swift form for the condition {condition!r}: add it to ASK_WHEN and CatalogFunction.swift"
    base = {p["name"]: p.get("default") for p in method["params"]}
    cases = {
        "always": [({}, True)],
        "turning off": [({"enable": False}, True), ({"enable": True}, False)],
        "turning on": [({"enable": True}, True), ({"enable": False}, False)],
        "on, with off periods": [
            ({"enable": True, "off_periods": [{"begin": 0, "end": 3600}]}, True),
            ({"enable": True, "off_periods": []}, False),
            ({"enable": False, "off_periods": [{"begin": 0, "end": 3600}]}, False),
        ],
    }[condition]
    for arguments, expected in cases:
        if bool(ask({**base, **arguments})) != expected:
            return f"{name}: the condition {condition!r} doesn't match utils/confirmations.py for {arguments}"
    return None


def revision() -> str:
    """pyinternetbox's commit, or its version when it isn't a git checkout."""
    checkout = Path(internetbox_client.__file__).resolve().parent.parent
    result = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=checkout, capture_output=True, text=True, check=False)
    if result.returncode == 0:
        return f"commit `{result.stdout.strip()}`"
    try:
        return f"version {version('pyinternetbox')}"
    except PackageNotFoundError:
        return "an unknown version"


def render(methods: list[dict], source: str) -> str:
    in_app = [o for o in methods if MAP[key(o)][0] != L]
    tiers = Counter(MAP[key(o)][0] for o in methods)
    actions = Counter(o["action"] for o in in_app)
    lines = [
        "# 05 · Feature catalog",
        "",
        f"The pyinternetbox functions the app uses, and where. Generated from pyinternetbox ({source}) by [`tools/gen_feature_catalog.py`](https://github.com/oregonpillow/netzli/blob/main/tools/gen_feature_catalog.py): don't edit this file by hand (see *Keeping this up to date* below).",
        "",
        "The app doesn't port all of pyinternetbox: only the everyday features and a handful of advanced ones (decision D3 in [00-overview.md](00-overview.md)). Every other function is *Left out* and named under its group, so leaving it out is a decision, not an oversight. People who need those can use pyinternetbox or the router's web page.",
        "",
        "**The source of truth for every request is the Python method.** Port each function from `internetbox_client/resources/<group>.py`: same endpoint, same payload, same checks, and the router quirks its docstring describes. The *Endpoints* column only names the calls found in the method's source; methods that build their payload in helpers (e.g. `wifi.set_network`) show none. Read the code.",
        "",
        "## Columns",
        "",
        "- **Action**: pyinternetbox's label. `read` changes nothing. **write** changes a setting. **disruptive** cuts the internet or Wi-Fi for others.",
        "- **Tier**:",
        "    - *Everyday*: always visible.",
        "    - *Advanced*: only visible with Advanced mode on (Settings › Advanced mode).",
        "    - *Internal*: no screen of its own; other features use it, e.g. the live-metrics engine.",
        "    - *Left out*: not in the app. Not in the tables; listed by name under each group, and in *Groups left out*.",
        "- **Ask first**: the app asks before running it. The question comes from `utils/confirmations.py`; the condition says when it applies.",
        '- **Auth**: "no" means it works without the password (see `docs/reference/without-password.md` in pyinternetbox).',
        "",
        "## Totals",
        "",
        f"- {len(in_app)} functions in the app: {actions['read']} reads, {actions['write']} writes, {actions['disruptive']} disruptive",
        f"- {tiers[E]} Everyday, {tiers[A]} Advanced, {tiers[I]} Internal",
        f"- {tiers[L]} left out, of {len(methods)} in pyinternetbox",
        "",
        "InternetBoxKit ports exactly the functions in the tables, each with a golden case (02 › *Testing*). To add a left-out function later, give it a tier and a screen in the script's map, run the script again, then port it like the others.",
        "",
    ]

    groups: dict[str, list[dict]] = {}
    for o in methods:
        groups.setdefault(o["group"], []).append(o)
    left_out_groups = []
    for group, items in groups.items():
        used = [o for o in items if MAP[key(o)][0] != L]
        left = ", ".join(f"`{o['method']}`" for o in items if MAP[key(o)][0] == L)
        if not used:
            left_out_groups.append(f"- `{group}` (`{items[0]['file']}`): {left}")
            continue
        lines += [f"## `{group}`", "", f"Python: `{items[0]['file']}`", ""]
        lines += ["| Function | Action | Tier | Screen | Auth | Endpoints | Notes |", "| --- | --- | --- | --- | --- | --- | --- |"]
        for o in used:
            tier, screen, note = MAP[key(o)]
            signature = o["sig"].replace("'", "").replace("|", "\\|").replace(" -> str", "")
            endpoints = "<br>".join(f"`{e}`" for e in o["endpoints"]) or "see source"
            if o["secret"]:
                note = ("**Secret result.** " + note).strip()
            if o["confirm"]:
                note = (note + " **Ask first** (see below).").strip()
            if (back := READ_BACK.get(key(o))) is not None:
                note = (note + " " + back).strip()
            auth = "yes" if o["auth"] else "no"
            lines.append(
                f"| `{o['method']}{signature}` | {ACTION_LABELS[o['action']]} | {tier} | {screen} | {auth} | {endpoints} | {note} |"
            )
        lines.append("")
        if left:
            lines += [f"Left out: {left}.", ""]

    lines += ["## Groups left out", "", "None of these groups' functions are in the app:", "", *left_out_groups, ""]

    lines += [
        "## Questions to ask first",
        "",
        "Shown before the change, with the details of the change (secrets hidden). The text is pyinternetbox's (`utils/confirmations.py`), except where the app words it differently: then pyinternetbox's is shown under it. Translate it with the app's other text. The condition says when to ask; otherwise the change runs straight away.",
        "",
        "| Function | Ask when | Question |",
        "| --- | --- | --- |",
    ]
    for (group, method), (text, _) in QUESTIONS.items():
        if MAP[f"{group}.{method}"][0] != L:
            if (own := APP_QUESTIONS.get((group, method))) is not None:
                text = f'{own}<br>*pyinternetbox: "{text}"*'
            lines.append(f"| `{group}.{method}` | {CONDITIONS.get((group, method), 'always')} | {text} |")

    lines += [
        "",
        "The app adds one more warning of its own: **this iPhone will lose its connection**. It shows when a change affects the network this iPhone is on, e.g. Wi-Fi off, a new Wi-Fi password or channel, or a restart. See 01, *Safety*.",
        "",
        "## Keeping this up to date",
        "",
        "This file comes from [`tools/gen_feature_catalog.py`](https://github.com/oregonpillow/netzli/blob/main/tools/gen_feature_catalog.py). The script reads pyinternetbox's methods (signatures, `@write` and `@disruptive` labels, `@secret_result`, `auth_required=False`, endpoints, questions) and joins them with its hand-written map of tiers, screens and notes, the app's wording of some questions, and what to read back after each change. When pyinternetbox gains a method, the script stops with \"missing from MAP\" until the method is in the map, in a tier or as left out, so new functions can't be missed. A function in the app that changes something must say what to read back.",
        "",
        "To move a function to another tier or screen, or into the app, change the map and run the script again; how to run it is at the top of the script. It writes the app's `FunctionCatalog.swift` from the same data (02 › *The API groups*), and the golden requests of [`tools/export_golden_requests.py`](https://github.com/oregonpillow/netzli/blob/main/tools/export_golden_requests.py) cover the same functions.",
        "",
    ]
    return "\n".join(lines)


_SWIFT_TIERS = {E: ".everyday", A: ".advanced", I: ".internal"}


def _swift_string(text: str) -> str:
    escaped = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{escaped}"'


def _swift_json(value: object) -> str:
    if value is None:
        return ".null"
    if isinstance(value, bool):
        return f".bool({'true' if value else 'false'})"
    if isinstance(value, int):
        return f".int({value})"
    if isinstance(value, float):
        return f".double({value!r})"
    if isinstance(value, str):
        return f".string({_swift_string(value)})"
    sys.exit(f"No Swift form for the default value {value!r}")


def render_swift(methods: list[dict], source: str) -> str:
    """FunctionCatalog.swift: the functions in the app, with what the app needs to know about each (02, P0.4)."""
    lines = [
        f"// Generated by tools/gen_feature_catalog.py from pyinternetbox ({source.replace('`', '')}). Don't edit it by",
        "// hand: change the script's map and run it again (docs/05-feature-catalog.md, Keeping this up to date).",
        "// swift-format-ignore-file",
        "",
        "extension FunctionCatalog {",
        "    public static let functions: [CatalogFunction] = [",
    ]
    for o in methods:
        tier, screen, _ = MAP[key(o)]
        if tier == L:
            continue
        group, method = o["group"], o["method"]
        parameters = ", ".join(
            f".init({_swift_string(p['name'])}, {_swift_string(p['type'])}"
            + (f", default: {_swift_json(p['default'])})" if "default" in p else ")")
            for p in o["params"]
        )
        fields = [
            f"name: {_swift_string(key(o))}",
            f"parameters: [{parameters}]",
            f"action: .{o['action']}",
            f"secretResult: {'true' if o['secret'] else 'false'}",
            f"requiresPassword: {'true' if o['auth'] else 'false'}",
            f"tier: {_SWIFT_TIERS[tier]}",
            f"screen: {_swift_string(screen)}",
        ]
        if (entry := QUESTIONS.get((group, method))) is not None:
            fields.append(f"question: {_swift_string(APP_QUESTIONS.get((group, method), entry[0]))}")
            fields.append(f"askWhen: {ASK_WHEN[_condition(group, method)]}")
        if (back := READ_BACK.get(key(o))) is not None:
            named = ", ".join(_swift_string(name) for name in dict.fromkeys(_FUNCTION.findall(back)))
            fields.append(f"readBack: .init({_swift_string(back)}, functions: [{named}])")
        lines.append("        CatalogFunction(")
        lines += [f"            {field}," for field in fields[:-1]]
        lines += [f"            {fields[-1]}", "        ),"]
    lines += ["    ]", "}", ""]
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("output", type=Path, help="the Markdown file to write: docs/05-feature-catalog.md")
    parser.add_argument("--swift", type=Path, default=SWIFT_CATALOG, help="the Swift file to write (default: %(default)s)")
    parser.add_argument("--json", type=Path, help="also write the raw method list to this file")
    args = parser.parse_args()

    methods = introspect()
    check(methods)
    source = revision()
    args.output.write_text(render(methods, source))
    args.swift.parent.mkdir(parents=True, exist_ok=True)
    args.swift.write_text(render_swift(methods, source))
    if args.json:
        args.json.write_text(json.dumps(methods, indent=1) + "\n")
    tiers = Counter(MAP[key(o)][0] for o in methods)
    print(f"{len(methods)} functions: " + ", ".join(f"{tiers[t]} {t}" for t in TIERS) + f". Written to {args.output} and {args.swift}")


if __name__ == "__main__":
    main()

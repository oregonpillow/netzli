# 05 · Feature catalog

The pyinternetbox functions the app uses, and where. Generated from pyinternetbox (commit `7fdbd4e`) by [`tools/gen_feature_catalog.py`](https://github.com/oregonpillow/netzli/blob/main/tools/gen_feature_catalog.py): don't edit this file by hand (see *Keeping this up to date* below).

The app doesn't port all of pyinternetbox: only the everyday features and a handful of advanced ones (decision D3 in [00-overview.md](00-overview.md)). Every other function is *Left out* and named under its group, so leaving it out is a decision, not an oversight. People who need those can use pyinternetbox or the router's web page.

**The source of truth for every request is the Python method.** Port each function from `internetbox_client/resources/<group>.py`: same endpoint, same payload, same checks, and the router quirks its docstring describes. The *Endpoints* column only names the calls found in the method's source; methods that build their payload in helpers (e.g. `wifi.set_network`) show none. Read the code.

## Columns

- **Action**: pyinternetbox's label. `read` changes nothing. **write** changes a setting. **disruptive** cuts the internet or Wi-Fi for others.
- **Tier**:
    - *Everyday*: always visible.
    - *Advanced*: only visible with Advanced mode on (Settings › Advanced mode).
    - *Internal*: no screen of its own; other features use it, e.g. the live-metrics engine.
    - *Left out*: not in the app. Not in the tables; listed by name under each group, and in *Groups left out*.
- **Ask first**: the app asks before running it. The question comes from `utils/confirmations.py`; the condition says when it applies.
- **Auth**: "no" means it works without the password (see `docs/reference/without-password.md` in pyinternetbox).

## Totals

- 102 functions in the app: 57 reads, 32 writes, 13 disruptive
- 49 Everyday, 26 Advanced, 27 Internal
- 142 left out, of 244 in pyinternetbox

InternetBoxKit ports exactly the functions in the tables, each with a golden case (02 › *Testing*). To add a left-out function later, give it a tier and a screen in the script's map, run the script again, then port it like the others.

## `devices`

Python: `internetbox_client/resources/devices.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `block(mac: str)` | **write** | Everyday | Device | yes | see source | The "Block internet" switch (01). Port the logic in devices.py: a device without a schedule gets one that blocks all week; one with a schedule follows it again. Its time limit is turned on too, and created without a limit (1440 minutes a day) if it has none. Read back: the schedule it returns, then `mst.get` and `mst.config(id)` for the time limit it turned on. |
| `get(expression: str \| None = None, flags: str \| None = None)` | read | Internal | — | yes | `Devices:get` | 130 KB for 25 devices. Source of the Bandwidth usage totals (day/week/month). Use filtered expressions. |
| `info()` | read | Everyday | Home, Router | no | `/sysbus/DeviceInfo:get` | No password needed. Model, firmware, serial number, uptime. |
| `memory_status()` | read | Internal | Router health | yes | `/sysbus/DeviceInfo/MemoryStatus:get` | Live RAM comes from the sysinfo event instead (see 04). |
| `network_xt()` | read | Internal | Live | yes | `Devices.Device.HGW:getEventLog` | Internet traffic history: 100 samples, one every 10 s. |
| `remove(mac: str)` | **write** | Everyday | Device | yes | `Devices.Device.{mac}:get`<br>`Devices:destroyDevice` | "Forget device", offline devices only. Also deletes its fixed IP, on the home network and the guest Wi-Fi, its schedule and its time limit; say so. Read back: `devices.summary`, without the device. |
| `rename(key: str, name: str)` | **write** | Everyday | Device | yes | `Devices.Device.{_device_key(key)}:set` | Read back: `devices.summary`. |
| `set_type(key: str, device_type: str)` | **write** | Everyday | Device | yes | `Devices.Device.{_device_key(key)}:set` | Icon picker. Offer DEVICE_TYPES from devices.py, with SF Symbols. Read back: `devices.summary`. |
| `summary()` | read | Everyday | Devices | yes | see source | The main device list. Built on the client from devices.get("lan and not self"). In Swift it returns typed values (interface, band), not pyinternetbox's English text (02). |
| `unblock(mac: str)` | **write** | Everyday | Device | yes | see source | Turns the schedule and time limit off, but keeps them. Read back: the schedule it returns, then `mst.get`, and `mst.config(id)` if the device's ID is listed. |
| `wake_on_lan(mac: str)` | **write** | Everyday | Device | yes | `/sysbus/WOL:sendWakeOnLan` | Nothing to read back: the device shows as connected once it's awake. |

Left out: `clear_traffic_history`, `remove_dns_name`, `reset_name`, `reset_traffic_counters`, `set_dns_name`, `topology`, `usb`.

## `sysbus`

Python: `internetbox_client/resources/sysbus.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `mibs(flag: str = (dslline \|\| sfp \|\| eth \|\| gpon) && wan)` | read | Internal | Internet | no | `/sysbus/NeMo/Intf/data:getMIBs` | Tells fibre (gpon) and DSL lines apart, for the capability check. |
| `net_dev_stats(interface: str = veip0)` | read | Internal | Live | yes | `/sysbus/NeMo/Intf/{interface}:getNetDevStats` | Live counters for veip0, bridge and Wi-Fi access points (wl0, wl1, wlguest2…). Ethernet ports are refused: Permission denied. |
| `time()` | read | Internal | Live | yes | `/sysbus/Time:getTime` | The router's clock: the offset between the router's and the phone's time on live charts (04). |
| `veip()` | read | Everyday | Internet | no | `/sysbus/NeMo/Intf/veip0:get` | Fibre: optical power (SignalRxPower is in thousandths of a dBm) and line rates. |

Left out: `gpio`, `multipath_tcp`, `nemo_has_flag`, `netmaster`, `time_status`, `veip_mibs`.

## `mitigation`

Python: `internetbox_client/resources/mitigation.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `status()` | read | Internal | Router health | no | `/sysbus/Temperature/X_SWISSCOM-COM_Mitigation:get` | Thermal mitigation: one sign for "Hot" (08, Q7). |

## `nmc`

Python: `internetbox_client/resources/nmc.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `backup()` | read | Advanced | Router > Backups | yes | see source | **Secret result.** Secret: the file holds passwords. Behind Face ID. Saved in Files. |
| `ip_conflicts()` | read | Everyday | Home (alerts) | no | `/sysbus/NMC:getIPConflicts` | No password needed. Show as an alert when not empty. |
| `lan_ip()` | read | Everyday | Network | yes | `/sysbus/NMC:getLANIP` | The router's address and the DHCP range. Read only: changing them is left out on purpose. Also read after login, for the router's home address (02 › *Discovery*). |
| `reboot(reason: str = pyinternetbox)` | **disruptive** | Everyday | Router | yes | `/sysbus/NMC:reboot` | Send the reason "Netzli" (the web UI sends "WebUI"). Afterwards, show a "Restarting…" screen that checks DeviceInfo:get until the router answers again. **Ask first** (see below). Read back: the "Restarting…" screen waits until `devices.info` answers again, then everything is read again. |
| `reboot_history()` | read | Internal | Home (alerts), Router | yes | `/sysbus/NMC/Reboot/Reboot:get` | Why the router last started, e.g. after a power cut: for Home's alert, the Router screen and the restart alert (06). |
| `reboot_info()` | read | Everyday | Router | yes | `/sysbus/NMC/Reboot:get` | Boot counter. |
| `restore(path: str)` | **disruptive** | Advanced | Router > Backups | yes | see source | File picker. Upload as multipart (see 03). The router then restarts. **Ask first** (see below). Read back: the "Restarting…" screen waits until `devices.info` answers again, then everything is read again. |
| `status()` | read | Internal | Home | no | `/sysbus/NMC:get` | No password needed. ActiveWANInterface. |
| `wan_status(details: bool = False)` | read | Everyday | Home, Internet | yes | `/sysbus/NMC:getWANStatus` | details=True: public IPv4 and IPv6, gateway and DNS. Without a session, only the basics. |

Left out: `backup_to_swisscom`, `bdd`, `delete_static_route`, `line_disconnections`, `network_config`, `orientation`, `phonebook_backup`, `set_static_route`, `static_routes`, `wan_mtu`.

## `dns`

Python: `internetbox_client/resources/dns.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `set_device_servers(servers: list[str])` | **write** | Advanced | Network > DNS | yes | `/sysbus/NMC/DHCPv4/DNSServers/User:set` | E.g. a Pi-hole. Up to 2 addresses; [] means "the router". Read back: `dns.user`. |
| `set_device_servers_ipv6(servers: list[str])` | **write** | Advanced | Network > DNS | yes | `/sysbus/NMC/DHCPv6/DNSServers/User:set` | Read back: `dns.user_ipv6`. |
| `user()` | read | Advanced | Network > DNS | yes | `/sysbus/NMC/DHCPv4/DNSServers/User:get` |  |
| `user_ipv6()` | read | Advanced | Network > DNS | yes | `/sysbus/NMC/DHCPv6/DNSServers/User:get` |  |

Left out: `cache`, `flush_cache`, `metrics`, `mode`, `set_cache_enabled`, `set_upstream_servers`, `settings`, `status`.

## `wifi`

Python: `internetbox_client/resources/wifi.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `activation_timer()` | read | Everyday | Wi-Fi > Guest | yes | `/sysbus/NMC/WlanTimer:getActivationTimer` | How long the guest Wi-Fi stays on: "Turns off: After 3 hours". The seconds left: the timer counts down (03 › Quirks to keep). |
| `guest()` | read | Everyday | Wi-Fi > Guest | yes | `/sysbus/NMC/Guest:get` |  |
| `radio(id: int \| str)` | read | Advanced | Live, Wi-Fi, Wi-Fi > Radio | yes | `/sysbus/NeMo/Intf/{_radio_interface(id)}:get` | Channel, load, interference and noise: poll every 15 s on the radio screen, 30 s on Gentle. By the radio's name, e.g. wifi0_bcm on an Internet Box 4, rad6g0 on a 5 Pro. |
| `scan(id: int \| str)` | **write** | Advanced | Wi-Fi > Nearby networks | yes | `/sysbus/NeMo/Intf/{_radio_interface(id)}:scan` | Labelled write, but it only scans: no confirmation needed. Waits up to 2 minutes: 6 GHz takes 38 s on an Internet Box 5 Pro. Nothing to read back: it returns the scan and changes nothing. |
| `search_channel(band: Literal[2.4GHz, 5GHz, 6GHz])` | **disruptive** | Advanced | Wi-Fi > Radio | yes | `/sysbus/NeMo/Intf/{radio_name}:startAutoChannelSelection` | **Ask first** (see below). Read back: `wifi.radio(id)` of the band's radio. |
| `set_band_enabled(band: Literal[2.4GHz, 5GHz, 6GHz], enable: bool)` | **disruptive** | Advanced | Wi-Fi > Radio | yes | see source | A switch on the band's own screen (owner). Turning a band off asks first. **Ask first** (see below). Read back: `wifi.radio(id)` of the band's radio, and `wifi.summary`, whose networks show whether they're up. |
| `set_channel(band: Literal[2.4GHz, 5GHz, 6GHz], channel: int \| Literal[auto], bandwidth: str \| None = None)` | **disruptive** | Advanced | Wi-Fi > Radio | yes | see source | Only offer the channels and widths in wifi.py (_5GHZ_CHANNELS, _BANDWIDTHS). 6 GHz: the radio's PossibleChannels. **Ask first** (see below). Read back: `wifi.radio(id)` of the band's radio, and `wifi.summary`, whose networks show their channel. |
| `set_enabled(enable: bool)` | **disruptive** | Everyday | Wi-Fi | yes | `/sysbus/NMC/Wifi:set` | Warn if this iPhone is on that Wi-Fi: "This iPhone will lose its connection to the router." **Ask first** (see below). Read back: `wifi.status`. |
| `set_guest_enabled(enable: bool, hours: int = 0)` | **disruptive** | Everyday | Wi-Fi > Guest | yes | `/sysbus/NMC/Guest:set`<br>`/sysbus/NMC/WlanTimer:setActivationTimer` | Turning it on asks how long first: 1 hour, 4 hours, 1 day, or until it's turned off (01 › Wi-Fi). Refused while Wi-Fi is off, as the router would turn all of Wi-Fi on with it: the switch is off then. **Ask first** (see below). Read back: `wifi.guest` and `wifi.activation_timer`. |
| `set_guest_network(ssid: str \| None = None, password: str \| None = None)` | **disruptive** | Everyday | Wi-Fi > Guest | yes | see source | Name and password only: the guest network can't be hidden. Same validation as wifi.py: _check_ssid, _check_password, different from the main network. **Ask first** (see below). Read back: `wifi.summary`. |
| `set_network(ssid: str \| None = None, password: str \| None = None, visible: bool \| None = None, band: Literal[2.4GHz, 5GHz, 6GHz] \| None = None)` | **disruptive** | Everyday | Wi-Fi | yes | see source | Port _check_changes, and the rule that bands with the same name need the same password. On a router without 6 GHz Wi-Fi of its own, 5 GHz's settings also go to 6 GHz (_copy_to_6ghz). Saves all bands at once, like the web UI: a device on one band may lose its connection as soon as that band changes. **Ask first** (see below). Read back: `wifi.summary`. |
| `set_steering_enabled(enable: bool)` | **disruptive** | Advanced | Wi-Fi | yes | `/sysbus/SSW/Steering:set` | Turning it on needs the same name and password on 2.4 and 5 GHz. **Ask first** (see below). Read back: `wifi.steering`. |
| `ssid()` | read | Internal | Wi-Fi | yes | `/sysbus/SSW/DataElements/Network/SSID:get` | 6 GHz entries (WLAN-Boxes). |
| `station_stats(id: int \| str)` | read | Internal | Live, Device | yes | `/sysbus/NeMo/Intf/{_access_point(id)}:getStationStats` | Live data for each Wi-Fi device: traffic counters, link rates, signal, standard. Counts from the router's side: Tx = the device's download. Takes an access point's number (`wl<n>`) or its name, e.g. "wlguest2". Live reads every access point, the guest ones too (04 › Guest Wi-Fi). |
| `status()` | read | Internal | Wi-Fi | yes | `/sysbus/NMC/Wifi:get` | Enable and ConfigurationMode, and TempEnable on an Internet Box 5 Pro, which answers only Status without the password. |
| `steering()` | read | Advanced | Wi-Fi | yes | `/sysbus/SSW/Steering:get` |  |
| `summary()` | read | Everyday | Wi-Fi | yes | see source | Names, passwords (shown after Face ID), channels, device counts. Plus "Share" with a Wi-Fi QR code. Built on wifi._access_points(), which the capability check uses too (02). |

Left out: `association_counts`, `guest_mibs`, `latest_power`, `per_antenna_rssi`, `power`, `set_device_steering`, `set_standard`, `set_wlan_box_sync`, `set_wps_enabled`, `spectrum_info`, `start_wps_pairing`, `steering_exception_list`, `steering_log`, `steering_master_config`, `steering_operating_standards`, `steering_radio`, `stop_wps_pairing`.

## `lan`

Python: `internetbox_client/resources/lan.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `ethernet_port(port: int = 4)` | read | Everyday | Live > Ports | yes | `Devices.Device.ETH{port}:get` | Link speed and duplex, and the devices behind the port (LLinks). |

Left out: `ipv4_network`, `ipv6_configuration`, `mac`, `mac_lookup`, `mibs`, `parameters`.

## `events`

Python: `internetbox_client/resources/events.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `device_network(macs: Sequence[str])` | read | Internal | Live | yes | `eventmanager:open_channel` |  |
| `ethernet_ports(ports: Sequence[str] \| None = None)` | read | Internal | Live | yes | `eventmanager:open_channel` |  |
| `log(mac: str)` | read | Internal | Live | yes | `Devices.Device.{mac.upper()}:getEventLog` | getEventLog type "network": history for a Wi-Fi device (100 samples, every 15 s) or a port ETH0 to ETH4 (72 samples, every 15 s). |
| `open_channel(events: Sequence[Mapping[str, Any]])` | read | Internal | Live | yes | `eventmanager:open_channel` | CPU, sysinfo and device events (see 04). |
| `poll(id: int)` | read | Internal | Live | yes | `eventmanager:get_events` | Long polling: answers at once if there are events, otherwise after about 10 s. Poll again at once: the router closes a channel that isn't polled for more than about 8 s. Its own timeout, outside the limit of 3 requests (02). |
| `subscribe(events: Sequence[Mapping[str, Any]], id: int)` | read | Internal | Live | yes | `eventmanager:subscribe` |  |
| `unsubscribe(events: Sequence[Mapping[str, Any]], id: int)` | read | Internal | Live | yes | `eventmanager:unsubscribe` |  |

Left out: `handler`, `service`.

## `wireguard`

Python: `internetbox_client/resources/wireguard.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `add_client(name: str, endpoint: str \| None = None, intranet_access: bool = True)` | **write** | Everyday | Remote access | yes | `/sysbus/NMC:getLANIP`<br>`/sysbus/NMC:getWANStatus`<br>`/sysbus/WireGuard/Server/default/Client/{name}:GeneratePrivateKeyAndGetQRConfig`<br>`/sysbus/WireGuard/Server/default/Client/{name}:_del`<br>`/sysbus/WireGuard/Server/default/Client/{name}:_set`<br>`/sysbus/WireGuard/Server/default/Client:_add` | **Secret result.** Shows the configuration as a QR code, or shares it as a .conf file to the WireGuard app. Secret: the router doesn't keep the private key, so the app keeps the configuration in the Keychain, on this iPhone only, to show it again on the VPN device's screen. Read back: `wireguard.clients`. |
| `app_status()` | read | Internal | Remote access | yes | `/sysbus/WireGuard:_get` | Whether WireGuard is available. |
| `client_status(alias: str)` | read | Everyday | Remote access | yes | `/sysbus/WireGuard/Server/default/Client/{alias}/InfoStats:_get` | Connected, and data sent and received. |
| `clients()` | read | Everyday | Remote access | yes | `/sysbus/WireGuard/Server/default/Client:_get` |  |
| `delete_client(name: str)` | **write** | Everyday | Remote access | yes | `/sysbus/WireGuard/Server/default/Client/{name}:_del` | Read back: `wireguard.clients`, without the client. |
| `server_status()` | read | Everyday | Remote access | yes | `/sysbus/WireGuard/Server:_get` |  |
| `set_client(name: str, enabled: bool \| None = None, intranet_access: bool \| None = None)` | **write** | Everyday | Remote access | yes | `/sysbus/WireGuard/Server/default/Client/{name}:_set` | On or off, and "Can reach devices at home" (intranet access). Read back: `wireguard.clients`. |
| `set_server_enabled(enable: bool)` | **disruptive** | Everyday | Remote access | yes | `/sysbus/WireGuard/Server/default:_set` | Turning it on is refused while a port forwarding rule that's on sends the VPN's UDP port (ListenPort) to a device (08 › H23): the switch offers to turn the rule off first (01 › Remote access). **Ask first** (see below). Read back: `wireguard.server_status`. |

Left out: `set_enabled`.

## `firewall`

Python: `internetbox_client/resources/firewall.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `delete_dmz()` | **write** | Advanced | Security > DMZ | yes | `/sysbus/Firewall:deleteDMZ` | Choosing no device. Doesn't ask. Read back: `firewall.dmz`. |
| `delete_port_forwarding(name: str)` | **write** | Advanced | Security > Port forwarding, Device | yes | `/sysbus/Firewall:deletePortForwarding` | Asks first, naming the port and the device. Read back: `firewall.port_forwarding`, without the rule. |
| `dmz()` | read | Advanced | Security > DMZ, Home (alerts) | yes | `/sysbus/Firewall:getDMZ` | Home shows an alert while a device is exposed. |
| `enable_port_forwarding(name: str, enable: bool = True)` | **write** | Advanced | Security > Port forwarding, Device, Remote access | yes | `/sysbus/Firewall:setPortForwarding` | Each rule's switch, which keeps the rest of the rule. Turning on the VPN offers to turn off a rule for its port first, also without Advanced mode (01 › Remote access). Refuses a rule that would take the VPN's port while the VPN is on: turning it on offers to turn the VPN off first. Read back: `firewall.port_forwarding`. |
| `ipv6_level()` | read | Advanced | Security | yes | `/sysbus/Firewall:getFirewallIPv6Level` | The firewall's mode shows by this level, as on the router's web page (03). |
| `level()` | read | Advanced | Security | yes | `/sysbus/Firewall:getFirewallLevel` | Show "Custom" if the router is set to it: custom rules are left out, so point to the router's web page. |
| `port_forwarding()` | read | Advanced | Security > Port forwarding, Device, Remote access | yes | `/sysbus/Firewall:getPortForwarding` | Also shown on the target device's screen. Remote access reads it for the VPN's port, also without Advanced mode (01 › Remote access). |
| `set_dmz(destination_ip: str)` | **write** | Advanced | Security > DMZ | yes | `/sysbus/Firewall:setDMZ` | Pick the device from a list, as for port forwarding. Asks first: "Expose “Raspberry Pi” to the internet? It then gets every connection from the internet that no rule forwards." Read back: `firewall.dmz`. |
| `set_ipv6_level(level: Literal[Off, Medium, High, Custom])` | **write** | Advanced | Security | yes | `/sysbus/Firewall:setFirewallIPv6Level` | From the same picker as `firewall.set_level`, after it. Read back: `firewall.ipv6_level`. |
| `set_level(level: Literal[Low, Medium, High, Custom])` | **write** | Advanced | Security | yes | `/sysbus/Firewall:setFirewallLevel` | One picker for both levels, as on the router's web page: Off (Low, and Off for IPv6), Standard (Medium) and Strict (High). Not Custom: custom rules are left out (01 › Security (A)). Read back: `firewall.level`. |
| `set_port_forwarding(name: str, destination_ip: str, external_port: str, internal_port: str \| None = None, protocol: Literal[tcp, udp, both] = both, enabled: bool = True)` | **write** | Advanced | Security > Port forwarding, Device | yes | `/sysbus/Firewall:setPortForwarding` | Pick the device from a list, not by IP address. Suggest a fixed IP first, like the MCP tool does. Refuses a rule that would take the VPN's port while the VPN is on: saving it offers to turn the VPN off first (01 › Security (A)). Read back: `firewall.port_forwarding`. |
| `set_upnp_enabled(enable: bool)` | **write** | Advanced | Security | yes | `/sysbus/Firewall:set` | Doesn't ask. Read back: `firewall.status`. |
| `status()` | read | Advanced | Security, Home (alerts) | yes | `/sysbus/Firewall:get` | Shows the UPnP setting. Home shows an alert while UPnP is on. |

Left out: `custom_policy`, `custom_rule`, `custom_rules`, `delete_all_port_forwarding`, `delete_custom_rule`, `delete_ipv6_pinhole`, `delete_protocol_forwarding`, `enable_custom_rule`, `ipv6_pinholes`, `protocol_forwarding`, `respond_to_ping`, `set_custom_policy`, `set_custom_rule`, `set_ipv6_pinhole`, `set_protocol_forwarding`, `set_respond_to_ping`, `upnp_description`.

## `led`

Python: `internetbox_client/resources/led.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `set(type: Literal[Status, Wireless], brightness: int = 100)` | **write** | Everyday | Router > Lights | yes | `/sysbus/LEDs/LED/{camel(type)}:set` | Brightness for each light. A good Shortcuts action: dim the lights at night. Read back: `led.status(type)` of the same light. |
| `status(type: Literal[Status, Wireless])` | read | Everyday | Router > Lights | yes | `/sysbus/LEDs/LED/{camel(type)}:get` |  |

Left out: `morse_code`, `nmc_status`, `party_time`.

## `dhcp`

Python: `internetbox_client/resources/dhcp.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `add_static_lease(mac: str, ip: str, pool: Literal[default, guest] = default)` | **write** | Everyday | Device | yes | `/sysbus/DHCPv4/Server/Pool/{_pool(pool)}:addStaticLease` | "Always use the same IP address" on the device screen, on the network the device is on: home, or guest (10.128.0.0/16). The device gets it when it next connects. The router refuses a second address for a device that has one ("Lease is already static"): change_static_lease changes it. Read back: `dhcp.static_leases(pool)` of the same pool. |
| `change_static_lease(mac: str, ip: str, pool: Literal[default, guest] = default)` | **write** | Everyday | Device | yes | `/sysbus/DHCPv4/Server/Pool/{pool}:setStaticLease` | Tapping the fixed IP address opens the same sheet, to change it. The router changes it in place; the device gets it when it next connects. Read back: `dhcp.static_leases(pool)` of the same pool. |
| `delete_static_lease(mac: str, pool: Literal[default, guest] = default)` | **write** | Everyday | Device, Network | yes | `/sysbus/DHCPv4/Server/Pool/{_pool(pool)}:deleteStaticLease` | Read back: `dhcp.static_leases(pool)` of the same pool, without the device. |
| `static_leases(pool: Literal[default, guest] = default)` | read | Everyday | Device, Network | yes | `/sysbus/DHCPv4/Server/Pool/{_pool(pool)}:getStaticLeases` | Pools: default and guest. Network lists both. |

Left out: `ipv6_prefix_information`, `ipv6_prefix_leases`, `ipv6_server_status`, `leases`, `server_pool`, `stats`.

## `dyndns`

Python: `internetbox_client/resources/dyndns.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `hosts()` | read | Internal | Remote access | yes | `/sysbus/DynDNS:getHosts` | Suggested as the endpoint when adding a VPN device. |

Left out: `delete_host`, `global_enable`, `services`, `set_enabled`, `set_host`.

## `http_service`

Python: `internetbox_client/resources/http_service.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `current_user()` | read | Internal | — | yes | `/sysbus/HTTPService:getCurrentUser` | Can check the account's groups after login. |

## `scheduler`

Python: `internetbox_client/resources/scheduler.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `complete_schedules(schedule_type: str = WLAN)` | read | Internal | Devices, Internet blocking, Home | yes | `/sysbus/Scheduler:getCompleteSchedules` | type "ToD": every device's schedule in one call: on or off ("enable"), blocked now ("value": "Disable"), overrides. The source of "blocked" in the device list (01). |
| `device_schedule(mac: str)` | read | Everyday | Device > Schedule | yes | `/sysbus/Scheduler:getSchedule` |  |
| `enable_device_schedule(mac: str, enable: bool = True)` | **write** | Internal | Device > Schedule | yes | `/sysbus/Scheduler:enableSchedule` | devices.block and devices.unblock use it, and remove_device_schedule turns the schedule off with it first. *Block internet* is the device's one switch (08). Read back: `scheduler.device_schedule(mac)`. |
| `enable_wifi_schedule(enable: bool = True)` | **disruptive** | Everyday | Wi-Fi > Schedule | yes | see source | **Ask first** (see below). Read back: `scheduler.wifi_schedule`. |
| `override_device_schedule(mac: str, access: Literal[allow, block, schedule], until_next_change: bool = False)` | **write** | Everyday | Device > Schedule | yes | see source | "Allow until the schedule next blocks" or "Block until the schedule next allows": until_next_change=True, so they end by themselves. "Follow the schedule" is access "schedule", without until_next_change (01). The web UI doesn't have this. Read back: the schedule it returns. |
| `remove_device_schedule(mac: str)` | **write** | Everyday | Device > Schedule | yes | `/sysbus/Scheduler:removeSchedules` | Read back: `scheduler.device_schedule(mac)`, which is now {"status": false}. |
| `remove_wifi_schedule()` | **write** | Everyday | Wi-Fi > Schedule | yes | `/sysbus/Scheduler:enableSchedule`<br>`/sysbus/Scheduler:removeSchedules` | Read back: `scheduler.wifi_schedule`. |
| `set_device_schedule(mac: str, blocked_periods: list, enable: bool = True)` | **write** | Everyday | Device > Schedule | yes | `/sysbus/Scheduler:addSchedule` | Week editor. Times are seconds since Monday 00:00; periods across Sunday midnight are split (see 03). Read back: `scheduler.device_schedule(mac)`. |
| `set_wifi_schedule(off_periods: list, enable: bool = True)` | **disruptive** | Everyday | Wi-Fi > Schedule | yes | see source | The same week editor as for devices, without *All week*: it refuses Wi-Fi off all week. **Ask first** (see below). Read back: `scheduler.wifi_schedule`. |
| `wifi_schedule()` | read | Everyday | Wi-Fi | yes | `/sysbus/Scheduler:getSchedule` | E.g. "Wi-Fi is off every night 00:00 to 06:00". |

## `temperature`

Python: `internetbox_client/resources/temperature.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `sensor()` | read | Everyday | Router health | yes | `/sysbus/Temperature/Sensor:get` | Poll every 30 s while it's on screen. |

## `mst`

Python: `internetbox_client/resources/mst.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `config(id: str)` | read | Internal | Device > Time limit | yes | `/sysbus/ToD:getMST` |  |
| `delete(mac: str)` | **write** | Everyday | Device > Time limit | yes | `/sysbus/ToD:deleteMST` | Read back: `mst.get`, without the device's ID (`mst.config` would answer 404). |
| `get()` | read | Internal | Internet blocking | yes | `/sysbus/ToD:listMST` | Only the IDs of the time limits: the lower-case MAC without separators. mst.config and mst.stats give each one's details; for an ID that isn't listed they answer 404. |
| `set(mac: str, enable: bool = True, minutes_per_day: int \| None = None, allowed_time: dict \| None = None)` | **write** | Everyday | Device > Time limit | yes | `/sysbus/ToD:setMST` | Minutes for every day, or for each day of the week. 1440 minutes every day means no limit: show it so. Read back: `mst.config(id)`. |
| `stats(id: str)` | read | Everyday | Device > Time limit | yes | `/sysbus/ToD:statsMST` | Today's use: "consumed" and "left", in minutes. |
| `status()` | read | Internal | Internet blocking | yes | `/sysbus/ToD/MaxSurfTime:get` |  |

## `speedtest`

Python: `internetbox_client/resources/speedtest.py`

| Function | Action | Tier | Screen | Auth | Endpoints | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| `start(origin: str = webui, wait_for_lan_result: bool = False)` | **write** | Everyday | Home, Speed test | yes | see source | Takes about 50 s and uses the whole connection. See server.py run_speed_test for the polling logic. Read back: `speedtest.status`, every second until the test ends (03). |
| `status()` | read | Everyday | Speed test | yes | see source | Poll every 1 s while a test runs. Nested JSON strings: decode them (helpers.decode_nested_json). |

## Groups left out

None of these groups' functions are in the app:

- `voice` (`internetbox_client/resources/voice.py`): `call_list`, `clear_call_list`, `delete_call`, `groups`, `handsets`, `sip_extensions_status`, `status`, `trunks`
- `password_recovery` (`internetbox_client/resources/password_recovery.py`): `status`
- `wwan` (`internetbox_client/resources/wwan.py`): `device`, `device_results`, `mibs`, `status`
- `static` (`internetbox_client/resources/static.py`): `settings`, `translations`
- `security` (`internetbox_client/resources/security.py`): `home_security_status`, `package_management_status`, `user_exposure_status`
- `debug` (`internetbox_client/resources/debug.py`): `save_log_file`, `save_wifi_logs`, `status`, `wifi_driver_stats`
- `dect` (`internetbox_client/resources/dect.py`): `base_state`, `dspg`, `name`, `nemo_state`, `pairing_status`, `pin`, `radio_state`, `rfpi`, `ringtone`, `standard_version`, `version`
- `carddav` (`internetbox_client/resources/carddav.py`): `status`
- `genlog` (`internetbox_client/resources/genlog.py`): `next_logs`, `read_logs`
- `history` (`internetbox_client/resources/history.py`): `backup_entries`, `upgrade_entries`
- `phonebook` (`internetbox_client/resources/phonebook.py`): `add_contact`, `all_contacts`, `delete_contact`, `get_contact`, `modify_contact`
- `power_management` (`internetbox_client/resources/power_management.py`): `profiles`, `set_wifi_6ghz_power_saving`
- `oops_tracker` (`internetbox_client/resources/oops_tracker.py`): `oopses`, `status`
- `user_management` (`internetbox_client/resources/user_management.py`): `login_counters`, `user_log`
- `vpn` (`internetbox_client/resources/vpn.py`): `servers_config`, `status`
- `webui` (`internetbox_client/resources/webui.py`): `release_notes`, `status`
- `ap_services` (`internetbox_client/resources/ap_services.py`): `info`

## Questions to ask first

Shown before the change, with the details of the change (secrets hidden). The text is pyinternetbox's (`utils/confirmations.py`), except where the app words it differently: then pyinternetbox's is shown under it. Translate it with the app's other text. The condition says when to ask; otherwise the change runs straight away.

| Function | Ask when | Question |
| --- | --- | --- |
| `nmc.reboot` | always | Restart the router? Internet and Wi-Fi will be down for a few minutes.<br>*pyinternetbox: "Restart the router? Internet, Wi-Fi and phone will be down for a few minutes."* |
| `nmc.restore` | always | Replace all settings with this backup? The router then restarts: internet and Wi-Fi will be down for a few minutes.<br>*pyinternetbox: "Replace all settings with this backup? The router then restarts: internet, Wi-Fi and phone will be down for a few minutes."* |
| `wifi.set_enabled` | turning off | Turn off all Wi-Fi networks? Every wireless device will lose its connection.<br>*pyinternetbox: "Turn off all Wi-Fi networks? Every wireless device will lose its connection, including this computer if it's on Wi-Fi."* |
| `wifi.set_network` | always | Change the Wi-Fi settings? Wireless devices lose their connection and must reconnect, with the new password if it changed. |
| `wifi.set_guest_network` | always | Change the guest Wi-Fi settings? Devices on the guest network must reconnect, with the new password if it changed. |
| `wifi.set_guest_enabled` | turning off | Turn off the guest Wi-Fi? Devices on it will lose their connection. |
| `wifi.set_band_enabled` | turning off | Turn off this Wi-Fi band? Its devices move to another band, or lose their connection if they can't. |
| `wifi.set_channel` | always | Change the Wi-Fi channel? Devices on this band lose their connection for a moment, and for about a minute on 5 GHz channels 52 to 112, where the router first listens for radar. |
| `wifi.search_channel` | always | Let the router choose a new Wi-Fi channel now? If it changes, devices on this band lose their connection for a moment. |
| `wifi.set_steering_enabled` | turning on | Turn band steering on? The router then moves wireless devices between bands, and they lose their connection for a moment when it does. |
| `scheduler.set_wifi_schedule` | on, with off periods | Turn Wi-Fi off on a schedule? During the off periods, every wireless device loses its connection.<br>*pyinternetbox: "Turn Wi-Fi off on a schedule? During the off periods, every wireless device loses its connection, including this computer if it's on Wi-Fi."* |
| `scheduler.enable_wifi_schedule` | turning on | Turn on the Wi-Fi schedule? During its off periods, every wireless device loses its connection.<br>*pyinternetbox: "Turn on the Wi-Fi schedule? During its off periods, every wireless device loses its connection, including this computer if it's on Wi-Fi."* |
| `wireguard.set_server_enabled` | turning off | Turn off the VPN? VPN devices that are connected lose their connection.<br>*pyinternetbox: "Turn off the WireGuard VPN server? Connected VPN clients lose their connection."* |

The app adds one more warning of its own: **this iPhone will lose its connection**. It shows when a change affects the network this iPhone is on, e.g. Wi-Fi off, a new Wi-Fi password or channel, or a restart. See 01, *Safety*.

## Keeping this up to date

This file comes from [`tools/gen_feature_catalog.py`](https://github.com/oregonpillow/netzli/blob/main/tools/gen_feature_catalog.py). The script reads pyinternetbox's methods (signatures, `@write` and `@disruptive` labels, `@secret_result`, `auth_required=False`, endpoints, questions) and joins them with its hand-written map of tiers, screens and notes, the app's wording of some questions, and what to read back after each change. When pyinternetbox gains a method, the script stops with "missing from MAP" until the method is in the map, in a tier or as left out, so new functions can't be missed. A function in the app that changes something must say what to read back.

To move a function to another tier or screen, or into the app, change the map and run the script again; how to run it is at the top of the script. It writes the app's `FunctionCatalog.swift` from the same data (02 › *The API groups*), and the golden requests of [`tools/export_golden_requests.py`](https://github.com/oregonpillow/netzli/blob/main/tools/export_golden_requests.py) cover the same functions.

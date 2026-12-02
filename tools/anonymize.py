"""Replace personal data in recorded router answers, so they can go into a public repository (07, P0.5).

The rules are those of InternetBoxKit's Anonymizer (Anonymizer.swift), which ibox-probe uses for --record. Both give
the same result: Fixtures/anonymizer-sample.json has an input and the output this module gives for it, and the Swift
tests check that Anonymizer gives the same output. CI rewrites the sample's output with this module and fails if it
changed (--write-sample):

    cd ../pyinternetbox
    uv run python ../netzli/tools/anonymize.py --write-sample

The same value gets the same stand-in everywhere, so the answers still fit together:

1. Secrets, as hide_secrets finds them: "<hidden>".
2. Names of devices and networks: the values of HostName, FriendlyName, UserFriendlyName, DeviceName,
   DiscoveredDeviceName and SSID; of Name and Alias in a device (an object whose Key is a MAC address or holds a UUID,
   unlike the router's own interfaces, such as {"Key": "lan"}); of Name in a device's lists of names and mDNS services
   (objects with Source or ServiceName inside a device); of Alias in a VPN client (an object with a PreSharedKey);
   and the instance and host names in mDNS names, wherever they are ("Anna's iPhone" in
   "Anna's iPhone._companion-link._tcp.local.", "Annas-iPhone" in "Annas-iPhone.local."). They become "Network 1"
   (SSIDs) or "Device 1". The router's own names stay, since requests use them: those of its interfaces, such as
   "lan", "guest" or a server's "default", and the names it gives devices itself, from its defaults and its list of
   models: those in a device's Names with Source "default" or "dil", such as "Device" (as in "Devices.Device.HGW"),
   also with the number the router adds to tell devices apart ("Device-11"). Serial numbers (SerialNumber) become
   "SN0000000001", and the identifiers of Wi-Fi access points, which they send over the air (NASIdentifier),
   "0000000000000001". In DynDNS hosts (objects with service and hostname), the host name becomes "host1.example.net"
   and the user name "user1". Names of 2 characters or more are replaced inside other text too, as whole words (not
   next to a letter or digit), also where characters other than letters and digits are written as "_", as in mDNS
   record IDs ("PTR-Anna_s_iPhone__companion-link__tcp_local_" becomes "PTR-Device_1__companion-link__tcp_local_"),
   except in values of DeviceType, Type, Source, Tags and DiscoverySource. Names that are MAC or IP addresses are
   left to rules 4, 6 and 7.
3. UUIDs, in values and keys: "00000000-0000-0000-0000-000000000001". Not the nil UUID.
4. MAC addresses, in values and keys: "02:00:00:00:00:01", in the original's case and separator. Not
   00:00:00:00:00:00 or FF:FF:FF:FF:FF:FF. Once found, a MAC address is also replaced where it's written without
   separators or inside a longer string, e.g. a DHCP client ID "01:3c:22:fb:11:22:33".
5. Email addresses: "user1@example.com".
6. Public IPv4 addresses: "203.0.113.1". Private (RFC 1918), shared (100.64.0.0/10), loopback, link-local, multicast
   and reserved addresses stay: they're the same in many homes and don't identify one. Values of keys ending in Version
   aren't addresses, even when they look like one ("1.2.3.4").
7. IPv6 addresses: global ones "2001:db8::1", unique local ones "fd00::1", link-local ones "fe80::1". They're replaced
   whole: the last half of an address is often made from the device's MAC address.
8. Public keys (keys ending in PublicKey): 32 bytes of the stand-in's number, in base64.
9. User agents (values of UserAgent), which tell what apps a household uses: "Agent 1".
10. Vendor data in Wi-Fi scans (values of VendorIEs): []. Access points send it raw, and it can name a neighbour's
    device, its maker, model and serial number.

Stand-ins are numbered in the order the values first appear, reading objects by their sorted keys, so they're
numbered the same way in Swift and Python.
"""

from __future__ import annotations

import argparse
import base64
import ipaddress
import json
import re
import sys
from pathlib import Path

from internetbox_client.utils.helpers import HIDDEN, hide_secrets

SAMPLE = Path(__file__).resolve().parent.parent / "Fixtures/anonymizer-sample.json"

NAME_KEYS = {"HostName", "FriendlyName", "UserFriendlyName", "DeviceName", "DiscoveredDeviceName", "SSID"}
KEEP_TEXT_KEYS = {"DeviceType", "Type", "Source", "Tags", "DiscoverySource"}
# Where the router's own names for a device come from: its defaults and its list of models.
ROUTER_SOURCES = {"default", "dil"}

MAC = re.compile(
    r"(?<![0-9A-Fa-f])(?<![0-9A-Fa-f][:-])[0-9A-Fa-f]{2}([:-])[0-9A-Fa-f]{2}(?:\1[0-9A-Fa-f]{2}){4}(?![0-9A-Fa-f])(?![:-][0-9A-Fa-f])"
)
EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
IPV4 = re.compile(r"(?<![0-9A-Za-z.])[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}(?![0-9A-Za-z])(?!\.[0-9])")
IPV6 = re.compile(r"(?<![0-9A-Za-z:.])[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}(?![0-9A-Za-z:.])")
UUID = re.compile(r"(?<![0-9A-Fa-f-])[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}(?![0-9A-Fa-f-])")
# Whole values: "Anna's iPhone._companion-link._tcp.local." and "Annas-iPhone.local.", as mDNS records have them.
MDNS_INSTANCE = re.compile(r"([^._][^.]*)\._[A-Za-z0-9-]+\._(?:tcp|udp)\.local\.? *")
MDNS_HOST = re.compile(r"([A-Za-z0-9][A-Za-z0-9_-]*)\.local\.? *")
OCTET = re.compile(r"0|[1-9][0-9]{0,2}")


def is_mac(text: str) -> bool:
    match = MAC.search(text)
    return match is not None and match.group(0) == text


def is_public_ipv4(text: str) -> bool | None:
    """Whether a dotted address is public, i.e. could identify a home. None if it isn't an address: four numbers up to
    255, without leading zeros."""
    parts = text.split(".")
    if len(parts) != 4 or not all(OCTET.fullmatch(part) for part in parts):
        return None
    octets = [int(part) for part in parts]
    if any(octet > 255 for octet in octets):
        return None
    a, b, c, _ = octets
    local = (
        a in (0, 10, 127)
        or a >= 224
        or (a == 100 and 64 <= b <= 127)
        or (a == 169 and b == 254)
        or (a == 172 and 16 <= b <= 31)
        or (a == 192 and b == 168)
        or (a == 192 and b == 0 and c == 0)
        or (a == 198 and 18 <= b <= 19)
    )
    documentation = (a == 192 and b == 0 and c == 2) or (a == 198 and b == 51 and c == 100) or (a == 203 and b == 0 and c == 113)
    return not local and not documentation


def parse_ipv6(text: str) -> ipaddress.IPv6Address | None:
    """Like inet_pton: no zone (%en0)."""
    if "%" in text:
        return None
    try:
        return ipaddress.IPv6Address(text)
    except ValueError:
        return None


def is_address(text: str) -> bool:
    return is_mac(text) or is_public_ipv4(text) is not None or parse_ipv6(text) is not None


def is_device(value: dict) -> bool:
    """An object whose Key is a MAC address or holds a UUID, as devices on the network have."""
    key = value.get("Key")
    return isinstance(key, str) and (is_mac(key) or UUID.search(key) is not None)


def is_from_router(value: dict) -> bool:
    """Whether an entry in a device's Names is one the router gives it itself, e.g. {"Name": "Device", "Source": "default"}."""
    source = value.get("Source")
    return isinstance(source, str) and source in ROUTER_SOURCES


def router_names(device: dict) -> set[str]:
    """The names the router gives a device itself, also with the number it adds to tell devices apart: "Device",
    "Device-11"."""
    names = set()
    for entry in device.get("Names") or []:
        if isinstance(entry, dict) and is_from_router(entry) and isinstance(entry.get("Name"), str):
            names.add(entry["Name"])
            if isinstance(entry.get("Suffix"), str) and entry["Suffix"]:
                names.add(f"{entry['Name']}-{entry['Suffix']}")
    return names


def is_vpn_client(value: dict) -> bool:
    return any(key.lower() == "presharedkey" for key in value)


def underscored(text: str) -> str:
    """Text with each character other than a letter or digit written as "_"."""
    return re.sub(r"[^0-9A-Za-z]", "_", text)


def name_pattern(name: str) -> str:
    """A name, with each character other than a letter or digit also matching "_"."""
    return "".join(re.escape(c) if re.fullmatch(r"[0-9A-Za-z]", c) else f"(?:{re.escape(c)}|_)" for c in name)


class Anonymizer:
    def __init__(self) -> None:
        self.names: dict[str, str] = {}
        self.name_counts: dict[str, int] = {}
        self.names_in_text: re.Pattern | None = None
        self.underscored_names: dict[str, str] = {}
        self.macs: dict[str, int] = {}  # upper case, with colons
        self.emails: dict[str, str] = {}
        self.ipv4: dict[str, str] = {}
        self.ipv6: dict[str, str] = {}
        self.ipv6_counts: dict[str, int] = {}
        self.uuids: dict[str, str] = {}
        self.public_keys: dict[str, str] = {}
        self.user_agents: dict[str, str] = {}

    def anonymize(self, values: list) -> list:
        """Anonymize recorded values together: names and MAC addresses found in one are replaced in all."""
        for value in values:
            self._collect(value, in_device=False)
        # Whole words, longest first, so "Anna's iPhone 2" is replaced before "Anna's iPhone".
        words = sorted((name for name in self.names if len(name) >= 2), key=lambda name: (-len(name), name))
        if words:
            self.names_in_text = re.compile(r"(?<![0-9A-Za-z])(?:" + "|".join(map(name_pattern, words)) + r")(?![0-9A-Za-z])")
        for word in words:
            self.underscored_names.setdefault(underscored(word), word)
        return [self._transform(hide_secrets(value), None) for value in values]

    # Collecting names and MAC addresses

    def _collect(self, value: object, in_device: bool) -> None:
        if isinstance(value, dict):
            device = is_device(value)
            own = router_names(value) if device else set()
            has_name = device or (in_device and ("Source" in value or "ServiceName" in value) and not is_from_router(value))
            has_alias = device or is_vpn_client(value)
            is_dyndns_host = "service" in value and "hostname" in value
            for key in sorted(value):
                self._collect_macs(key)
                child = value[key]
                if isinstance(child, str) and child:
                    if key == "SerialNumber":
                        self._name(child, "SN")
                    elif key == "NASIdentifier":
                        self._name(child, "NAS")
                    elif is_dyndns_host and key in ("hostname", "username"):
                        self._name(child, "host" if key == "hostname" else "user")
                    elif key in NAME_KEYS or (child not in own and ((key == "Name" and has_name) or (key == "Alias" and has_alias))):
                        self._name(child, "Network" if key == "SSID" else "Device")
                self._collect(child, in_device or device)
        elif isinstance(value, list):
            for element in value:
                self._collect(element, in_device)
        elif isinstance(value, str):
            self._collect_macs(value)
            if match := MDNS_INSTANCE.fullmatch(value) or MDNS_HOST.fullmatch(value):
                self._name(match.group(1), "Device")

    def _name(self, text: str, kind: str) -> None:
        if text in self.names or HIDDEN in text or is_address(text):
            return
        count = self.name_counts.get(kind, 0) + 1
        self.name_counts[kind] = count
        stand_ins = {"SN": f"SN{count:010d}", "NAS": f"{count:016X}", "host": f"host{count}.example.net", "user": f"user{count}"}
        self.names[text] = stand_ins.get(kind, f"{kind} {count}")

    def _collect_macs(self, string: str) -> None:
        for match in MAC.finditer(string):
            normalized = match.group(0).upper().replace("-", ":")
            if normalized not in ("00:00:00:00:00:00", "FF:FF:FF:FF:FF:FF") and normalized not in self.macs:
                self.macs[normalized] = len(self.macs) + 1

    # Transforming

    def _transform(self, value: object, key: str | None) -> object:
        if key == "VendorIEs":
            return []
        if isinstance(value, dict):
            result = {}
            for child_key in sorted(value):
                result[self._text(child_key, None)] = self._transform(value[child_key], child_key)
            return result
        if isinstance(value, list):
            return [self._transform(element, key) for element in value]
        if isinstance(value, str):
            if key is not None and key.lower().endswith("publickey") and value and value != HIDDEN:
                return self._public_key(value)
            if key == "UserAgent" and value:
                return self.user_agents.setdefault(value, f"Agent {len(self.user_agents) + 1}")
            return self._text(value, key)
        return value

    def _text(self, string: str, key: str | None) -> str:
        result = string
        if key not in KEEP_TEXT_KEYS:
            if string in self.names:
                return self.names[string]
            if self.names_in_text is not None:
                result = self.names_in_text.sub(lambda match: self._name_stand_in(match.group(0)), result)
        result = UUID.sub(lambda match: self._uuid(match.group(0)), result)
        result = MAC.sub(lambda match: self._mac(match.group(0)), result)
        result = self._replace_known_macs(result)
        result = EMAIL.sub(lambda match: self._email(match.group(0)), result)
        if not (key or "").endswith("Version"):
            result = IPV4.sub(lambda match: self._ipv4(match.group(0)), result)
        return IPV6.sub(lambda match: self._ipv6(match.group(0)), result)

    def _name_stand_in(self, match: str) -> str:
        if match in self.names:
            return self.names[match]
        name = self.underscored_names.get(underscored(match))
        return underscored(self.names[name]) if name is not None else match

    # UUIDs

    def _uuid(self, match: str) -> str:
        if not match.strip("0-"):
            return match
        return self.uuids.setdefault(match.lower(), f"00000000-0000-0000-0000-{len(self.uuids) + 1:012d}")

    # MAC addresses

    @staticmethod
    def _mac_stand_in(number: int, separator: str, lowercase: bool) -> str:
        stand_in = separator.join(["02", "00", "00", "00", f"{(number >> 8) & 0xFF:02X}", f"{number & 0xFF:02X}"])
        return stand_in.lower() if lowercase else stand_in

    def _mac(self, match: str) -> str:
        normalized = match.upper().replace("-", ":")
        if normalized in ("00:00:00:00:00:00", "FF:FF:FF:FF:FF:FF"):
            return match
        number = self.macs.setdefault(normalized, len(self.macs) + 1)
        return self._mac_stand_in(number, "-" if "-" in match else ":", any(character.islower() for character in match))

    def _replace_known_macs(self, string: str) -> str:
        """Known MAC addresses written another way: without separators, or inside a longer string."""
        result = string
        for mac, number in sorted(self.macs.items(), key=lambda item: item[1]):
            pairs = mac.split(":")
            for separator in (":", "-", ""):
                form = re.compile(re.escape(separator.join(pairs)), re.IGNORECASE)
                result = form.sub(
                    lambda match, sep=separator, n=number: self._mac_stand_in(n, sep, any(c.islower() for c in match.group(0))), result
                )
        return result

    # Email addresses

    def _email(self, match: str) -> str:
        return self.emails.setdefault(match.lower(), f"user{len(self.emails) + 1}@example.com")

    # IP addresses

    def _ipv4(self, match: str) -> str:
        if is_public_ipv4(match) is not True:
            return match
        if match not in self.ipv4:
            number = len(self.ipv4) + 1
            self.ipv4[match] = f"203.0.113.{number}" if number <= 254 else f"198.51.100.{(number - 254) % 254 + 1}"
        return self.ipv4[match]

    def _ipv6(self, match: str) -> str:
        address = parse_ipv6(match)
        if address is None:
            return match
        packed = address.packed
        if packed[:4] == b"\x20\x01\x0d\xb8":
            return match
        if 0x20 <= packed[0] <= 0x3F:
            kind = "2001:db8::"
        elif 0xFC <= packed[0] <= 0xFD:
            kind = "fd00::"
        elif packed[0] == 0xFE and 0x80 <= packed[1] <= 0xBF:
            kind = "fe80::"
        else:
            return match
        canonical = address.compressed
        if canonical not in self.ipv6:
            number = self.ipv6_counts.get(kind, 0) + 1
            self.ipv6_counts[kind] = number
            self.ipv6[canonical] = f"{kind}{number:x}"
        return self.ipv6[canonical]

    # Public keys

    def _public_key(self, key: str) -> str:
        if key not in self.public_keys:
            number = len(self.public_keys) + 1
            self.public_keys[key] = base64.b64encode(bytes([number % 256]) * 32).decode()
        return self.public_keys[key]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--write-sample", action="store_true", help=f"rewrite the output in {SAMPLE.name} from its input")
    args = parser.parse_args()
    if not args.write_sample:
        parser.print_help()
        return 2
    sample = json.loads(SAMPLE.read_text())
    sample["output"] = Anonymizer().anonymize(sample["input"])
    SAMPLE.write_text(json.dumps(sample, indent=1, ensure_ascii=False, sort_keys=True) + "\n")
    print(f"Wrote {SAMPLE}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

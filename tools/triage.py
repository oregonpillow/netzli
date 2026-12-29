#!/usr/bin/env python3
"""Triage for Netzli's issues on GitHub (docs/02-architecture.md › Issues and contributions, 07 › P10.4).

`.github/workflows/triage.yml` runs it when an issue or a comment is posted or edited, except by the workflow itself.
Python's standard library only.

- **The router**: labels the router's model from Netzli's report, e.g. "router: IB5-P-00", or from what the person
  wrote without it, e.g. "Internet-Box 4"; and "untested router" when 00's table doesn't say Tested ✅.
- **The version**: when the report's version of Netzli is older than the latest release, it asks, once, to try that.
- **What's missing**: a problem (`bug`, `router support`) without the report, or the router's model and Netzli's
  version, gets "needs info" and a comment saying how to make the report, once. An answer from the person who posted it
  removes the label, and opens the issue again if `stale.yml` closed it after 14 days without one.
- **Privacy**: what looks like a MAC address, a public IPv4 address, an IPv6 address, an e-mail address, a WireGuard key
  or configuration, or a password written out becomes "[removed]" in the post, which gets the label "privacy" and a
  comment that doesn't repeat it. GitHub keeps the post's earlier version, which only the owner can delete: the comment
  asks them to. Attached .json and .txt files are checked too, and what's in an attached .zip, as Netzli shares the
  router's answers in one; they get the label, as a workflow can't remove them. The stand-ins Netzli's file of the
  router's answers uses are fine: 02:00:00:00:…, 192.0.2.0/24, 2001:db8::/32 and the
  like (02 › Problem reports).

    python3 tools/triage.py             # in the workflow: the event from GITHUB_EVENT_PATH, with GITHUB_TOKEN
    python3 tools/triage.py --dry-run   # prints what it would do, and changes nothing

`tools/test_triage.py` tests it.
"""

import argparse
import base64
import binascii
import hashlib
import io
import ipaddress
import json
import os
import re
import sys
import urllib.error
import urllib.request
import zipfile
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OVERVIEW = ROOT / "docs" / "00-overview.md"
OWNER = "oregonpillow"
REMOVED = "[removed]"
MARKER = "<!-- netzli-triage:{} -->"
PROBLEM_LABELS = {"bug", "router support"}
MAX_ATTACHMENT = 10_000_000

# --- What a post says ---------------------------------------------------------------------------------------------

# What GitHub writes for a field of a form left empty.
NO_RESPONSE = "_No response_"
NETZLI_LINE = re.compile(r"^Netzli: (\d+(?:\.\d+){1,2}) \((\d+)\)", re.MULTILINE)
ROUTER_LINE = re.compile(r"^Router: ([A-Za-z0-9._+-]+)[,\s]", re.MULTILINE)
VERSION = re.compile(r"\bNetzli\W{0,3}v?(\d+\.\d+(?:\.\d+)?)", re.IGNORECASE)


@dataclass(frozen=True)
class Router:
    """A row of 00's table of supported routers."""

    name: str
    product_class: str
    tested: bool


@dataclass
class Setup:
    """What a post says about the person's setup."""

    model: str | None = None
    tested: bool = False
    version: tuple[int, ...] | None = None
    has_report: bool = False


def routers(overview: str) -> list[Router]:
    """00 › Supported routers: each model, what it reports itself as, and whether it's been tested."""
    found = []
    section = overview.split("## Supported routers", 1)[-1]
    for line in section.splitlines():
        cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
        if len(cells) < 4 or cells[0] in ("Model", "") or set(cells[0]) <= set("-: "):
            if found and not line.startswith("|"):
                break
            continue
        found.append(Router(name=cells[0], product_class=cells[1].strip("`"), tested=cells[3] == "✅"))
    return found


def version_tuple(text: str) -> tuple[int, ...]:
    """ "1.0" as (1, 0, 0), so it's the same as "1.0.0"."""
    parts = [int(part) for part in text.lstrip("v").split(".")]
    return tuple(parts + [0] * (3 - len(parts)))


def normalized(text: str) -> str:
    """Letters and digits in lower case, each word once spaced: "Internet-Box 4." as "internet box 4"."""
    return " ".join(re.sub(r"[^a-z0-9]+", " ", text.lower()).split())


def setup(texts: list[str], table: list[Router]) -> Setup:
    """The router's model and Netzli's version: from Netzli's report if there's one, else from what the person wrote,
    e.g. "Internet-Box 4, Netzli 1.0.0 (310)"."""
    result = Setup()
    for text in texts:
        if (netzli := NETZLI_LINE.search(text)) and result.version is None:
            result.version = version_tuple(netzli.group(1))
            result.has_report = True
        if (router := ROUTER_LINE.search(text)) and result.model is None and router.group(1) != "none":
            model = router.group(1)
            if model != "model":
                result.model = model
    known = {router.product_class: router for router in table if router.product_class}
    if result.model is None:
        names = sorted(table, key=lambda router: len(router.name), reverse=True)
        for text in texts:
            plain = f" {normalized(text)} "
            for router in names:
                if f" {normalized(router.name)} " in plain or (router.product_class and f" {normalized(router.product_class)} " in plain):
                    result.model = router.product_class or router.name
                    break
            if result.model:
                break
    if result.version is None:
        for text in texts:
            if version := VERSION.search(text):
                result.version = version_tuple(version.group(1))
                break
    if result.model:
        router = known.get(result.model) or next((r for r in table if r.name == result.model), None)
        result.tested = bool(router and router.tested)
    return result


# --- Privacy ------------------------------------------------------------------------------------------------------

MAC = re.compile(
    r"(?<![0-9A-Fa-f])(?<![0-9A-Fa-f][:-])[0-9A-Fa-f]{2}([:-])[0-9A-Fa-f]{2}(?:\1[0-9A-Fa-f]{2}){4}"
    r"(?![0-9A-Fa-f])(?![:-][0-9A-Fa-f])"
)
IPV4 = re.compile(r"(?<![0-9A-Za-z.])\d{1,3}(?:\.\d{1,3}){3}(?![0-9A-Za-z])(?!\.\d)")
IPV6 = re.compile(r"(?<![0-9A-Za-z:.])[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}(?![0-9A-Za-z:])(?!\.[0-9A-Za-z])")
EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
KEY = re.compile(r"(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=(?![A-Za-z0-9+/=])")
WIREGUARD_LINE = re.compile(r"(?im)^(\s*(?:PrivateKey|PresharedKey|PublicKey|Endpoint)\s*=\s*)(\S.*?)\s*$")
PASSWORD = re.compile(
    r"(?i)\b(?:password|passwort|kennwort|mot de passe|parola d'ordine|passwd|pwd|ib_password|wpa key|wlan key|psk)"
    r"(\s*[:=]\s*)(\S+)"
)
# A line of Netzli's report saying what went wrong, e.g. "- 2 min ago: password: wrong password".
REPORT_PROBLEM = re.compile(r"^\s*- (?:\d+ (?:min|h|days) ago|yesterday)\b")
VERSION_BEFORE = re.compile(r"(?i)(?:version|firmware|hardware|build|ios|v)\W{0,4}$")

EXAMPLE_MACS = {"00:00:00:00:00:00", "FF:FF:FF:FF:FF:FF", "AA:BB:CC:DD:EE:FF", "00:11:22:33:44:55", "11:22:33:44:55:66"}
SAFE_EMAIL_DOMAINS = ("example.com", "example.org", "example.net", "users.noreply.github.com")
SAFE_EMAILS = {"git@github.com"}
PLACEHOLDERS = {"<hidden>", "<removed>", REMOVED, "***", "…", "...", "xxx", "XXX", "none", "None", '""', "''"}


def is_personal_mac(mac: str) -> bool:
    normalized_mac = mac.upper().replace("-", ":")
    return normalized_mac not in EXAMPLE_MACS and not normalized_mac.startswith("02:00:00:00:")


def is_personal_ipv4(text: str, before: str) -> bool:
    try:
        address = ipaddress.IPv4Address(text)
    except ValueError:
        return False
    if VERSION_BEFORE.search(before):
        return False
    documentation = any(address in ipaddress.IPv4Network(net) for net in ("192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24"))
    return address.is_global and not documentation


def is_personal_ipv6(text: str) -> bool:
    try:
        address = ipaddress.IPv6Address(text)
    except ValueError:
        return False
    if address in ipaddress.IPv6Network("2001:db8::/32") or address.is_multicast or address.is_unspecified:
        return False
    if address.is_loopback:
        return False
    if address.is_link_local or address in ipaddress.IPv6Network("fc00::/7"):
        # The stand-ins, fe80::1 and fd00::1: an interface's own ID is often made from its MAC address.
        return int(address) & ((1 << 64) - 1) > 0xFFFF or (int(address) >> 64) & ((1 << 48) - 1) != 0
    return address.is_global or address in ipaddress.IPv6Network("2000::/3")


def is_personal_email(email: str) -> bool:
    lowered = email.lower()
    return lowered not in SAFE_EMAILS and not lowered.endswith(SAFE_EMAIL_DOMAINS)


def is_personal_key(key: str) -> bool:
    try:
        data = base64.b64decode(key, validate=True)
    except (binascii.Error, ValueError):
        return False
    # The stand-ins of Netzli's file: 32 bytes of the same number.
    return len(data) == 32 and len(set(data)) > 1


def redact(text: str) -> tuple[str, list[str]]:
    """The text with what looks private replaced by "[removed]", and what kinds were found, e.g. "a MAC address"."""
    kinds: list[str] = []

    def found(kind: str) -> None:
        if kind not in kinds:
            kinds.append(kind)

    def lines(transform) -> str:
        return "".join(transform(line) for line in text.splitlines(keepends=True))

    def wireguard(match: re.Match) -> str:
        if match.group(2) in PLACEHOLDERS:
            return match.group(0)
        found("a WireGuard configuration")
        return match.group(1) + REMOVED

    text = WIREGUARD_LINE.sub(wireguard, text)

    def password_line(line: str) -> str:
        if REPORT_PROBLEM.match(line):
            return line

        def password(match: re.Match) -> str:
            value = match.group(2).rstrip(".,;)")
            if value in PLACEHOLDERS or value.startswith(("<", "[")) or value == NO_RESPONSE:
                return match.group(0)
            found("a password")
            return match.group(0)[: match.start(2) - match.start(0)] + REMOVED + match.group(2)[len(value) :]

        return PASSWORD.sub(password, line)

    text = lines(password_line)

    def key(match: re.Match) -> str:
        if not is_personal_key(match.group(0)):
            return match.group(0)
        found("a WireGuard key")
        return REMOVED

    text = KEY.sub(key, text)

    def mac(match: re.Match) -> str:
        if not is_personal_mac(match.group(0)):
            return match.group(0)
        found("a MAC address")
        return REMOVED

    text = MAC.sub(mac, text)

    def email(match: re.Match) -> str:
        if not is_personal_email(match.group(0)):
            return match.group(0)
        found("an e-mail address")
        return REMOVED

    text = EMAIL.sub(email, text)

    def ipv4(match: re.Match) -> str:
        if not is_personal_ipv4(match.group(0), match.string[max(0, match.start() - 24) : match.start()]):
            return match.group(0)
        found("a public IP address")
        return REMOVED

    text = IPV4.sub(ipv4, text)

    def ipv6(match: re.Match) -> str:
        if not is_personal_ipv6(match.group(0)):
            return match.group(0)
        found("an IPv6 address")
        return REMOVED

    text = IPV6.sub(ipv6, text)
    return text, kinds


ATTACHMENT = re.compile(
    r"https://github\.com/(?:user-attachments/files|[\w.-]+/[\w.-]+/files)/\d+/[^\s)\]>\"']+\.(?:json|txt|zip)", re.IGNORECASE
)


def attachments(text: str) -> list[str]:
    """The .json, .txt and .zip files attached to a post, by their addresses, each once."""
    return list(dict.fromkeys(ATTACHMENT.findall(text)))


def attached_text(name: str, data: bytes) -> str:
    """An attached file's text; for a .zip, what's in it, at most 10 MB in all. Nothing for a .zip that isn't one."""
    if not name.lower().endswith(".zip"):
        return data.decode("utf-8", errors="replace")
    texts: list[str] = []
    left = MAX_ATTACHMENT
    try:
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for member in archive.infolist():
                if member.is_dir() or left <= 0:
                    continue
                with archive.open(member) as file:
                    content = file.read(left)
                left -= len(content)
                texts.append(content.decode("utf-8", errors="replace"))
    except (zipfile.BadZipFile, zipfile.LargeZipFile, NotImplementedError, RuntimeError, EOFError, OSError):
        pass
    return "\n".join(texts)


def joined(kinds: list[str]) -> str:
    if len(kinds) <= 1:
        return "".join(kinds)
    return ", ".join(kinds[:-1]) + " and " + kinds[-1]


# --- Comments -----------------------------------------------------------------------------------------------------

NEEDS_INFO = (
    "Thanks for writing! To look into it, we need Netzli's report: in Netzli, *Settings › About › Report a problem*, "
    "then *Copy*, and paste it here in a comment. It says which iPhone, router and version of Netzli you have, and "
    "what went wrong lately, and nothing about your home.\n\n"
    "If you can't make it, tell us your router's model and Netzli's version (*Settings › About*), e.g. "
    '"Internet-Box 4, Netzli 1.0.0 (310)".'
)
UPDATE = (
    "Thanks! This is Netzli {version}, and the latest is {latest}. Could you update Netzli in the App Store, and tell "
    "us whether it still happens?"
)
PRIVACY = (
    "This post looked like it held {kinds}, so that's now replaced by “[removed]”. Everyone can read issues, so please "
    "leave out what can tell who you are or where you live; we don't need it.\n\n"
    f"@{OWNER}: GitHub keeps the post's earlier version. Please delete it from the post's edit history."
)
PRIVACY_FILE = (
    "The attached file `{name}` looks like it holds {kinds}. Everyone can read issues, and a workflow can't remove "
    "files: @{author}, please edit your post to remove the file's link, and make the file again with Netzli's *Report a "
    f"problem*, which leaves such things out.\n\n@{OWNER}: GitHub keeps the file at its address; it may need deleting."
)


# --- GitHub -------------------------------------------------------------------------------------------------------


class GitHub:
    """GitHub's REST API, with the workflow's token."""

    def __init__(self, token: str, repository: str, dry_run: bool = False):
        self.token = token
        self.repository = repository
        self.dry_run = dry_run

    def request(self, method: str, path: str, body: dict | None = None):
        if self.dry_run and method != "GET":
            print(f"{method} {path} {json.dumps(body, ensure_ascii=False)[:300] if body else ''}")
            return None
        url = path if path.startswith("https://") else f"https://api.github.com{path}"
        request = urllib.request.Request(
            url,
            method=method,
            data=json.dumps(body).encode() if body is not None else None,
            headers={
                "Accept": "application/vnd.github+json",
                "Authorization": f"Bearer {self.token}",
                "X-GitHub-Api-Version": "2022-11-28",
                "User-Agent": "netzli-triage",
            },
        )
        with urllib.request.urlopen(request, timeout=30) as response:
            data = response.read()
            return json.loads(data) if data else None

    def comments(self, number: int) -> list[dict]:
        found, page = [], 1
        while True:
            batch = self.request("GET", f"/repos/{self.repository}/issues/{number}/comments?per_page=100&page={page}")
            found += batch or []
            if not batch or len(batch) < 100:
                return found
            page += 1

    def add_labels(self, number: int, labels: list[str]) -> None:
        self.request("POST", f"/repos/{self.repository}/issues/{number}/labels", {"labels": labels})

    def remove_label(self, number: int, label: str) -> None:
        name = urllib.request.quote(label, safe="")
        try:
            self.request("DELETE", f"/repos/{self.repository}/issues/{number}/labels/{name}")
        except urllib.error.HTTPError as error:
            if error.code != 404:
                raise

    def comment(self, number: int, text: str) -> None:
        self.request("POST", f"/repos/{self.repository}/issues/{number}/comments", {"body": text})

    def edit_issue(self, number: int, body: str) -> None:
        self.request("PATCH", f"/repos/{self.repository}/issues/{number}", {"body": body})

    def edit_comment(self, comment_id: int, body: str) -> None:
        self.request("PATCH", f"/repos/{self.repository}/issues/comments/{comment_id}", {"body": body})

    def reopen(self, number: int) -> None:
        self.request("PATCH", f"/repos/{self.repository}/issues/{number}", {"state": "open"})

    def latest_release(self) -> str | None:
        try:
            release = self.request("GET", f"/repos/{self.repository}/releases/latest")
        except urllib.error.HTTPError as error:
            if error.code == 404:
                return None
            raise
        return (release or {}).get("tag_name")

    def download(self, url: str) -> bytes | None:
        """An attached file, at most 10 MB. Nil if it can't be read."""
        request = urllib.request.Request(url, headers={"User-Agent": "netzli-triage"})
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                data = response.read(MAX_ATTACHMENT + 1)
        except (urllib.error.URLError, TimeoutError):
            return None
        return data if len(data) <= MAX_ATTACHMENT else data[:MAX_ATTACHMENT]


# --- Triage -------------------------------------------------------------------------------------------------------


@dataclass
class Post:
    """The issue or comment that was posted or edited."""

    kind: str  # "issue" or "comment"
    id: int
    body: str
    author: str


@dataclass
class Result:
    """What the triage did, for the log and the tests."""

    labels_added: list[str] = field(default_factory=list)
    labels_removed: list[str] = field(default_factory=list)
    comments: list[str] = field(default_factory=list)
    redacted: list[str] = field(default_factory=list)
    reopened: bool = False


def is_ours(comment: dict) -> bool:
    return "<!-- netzli-triage:" in (comment.get("body") or "")


def triage(event_name: str, event: dict, github, table: list[Router]) -> Result:
    result = Result()
    issue = event["issue"]
    if issue.get("pull_request"):
        return result
    number = issue["number"]
    author = issue["user"]["login"]
    labels = {label["name"] for label in issue.get("labels", [])}
    comments = github.comments(number)
    markers = {marker for comment in comments if is_ours(comment) for marker in re.findall(r"netzli-triage:([^ ]+)", comment["body"])}

    if event_name == "issue_comment":
        comment = event["comment"]
        post = Post("comment", comment["id"], comment.get("body") or "", comment["user"]["login"])
    else:
        post = Post("issue", number, issue.get("body") or "", author)

    def add(*names: str) -> None:
        new = [name for name in names if name not in labels]
        if new:
            github.add_labels(number, new)
            labels.update(new)
            result.labels_added += new

    def remove(name: str) -> None:
        if name in labels:
            github.remove_label(number, name)
            labels.discard(name)
            result.labels_removed.append(name)

    def say(marker: str, text: str) -> None:
        if marker in markers:
            return
        github.comment(number, f"{text}\n\n{MARKER.format(marker)}")
        markers.add(marker)
        result.comments.append(marker)

    # Privacy: the post itself, then the files attached to it.
    cleaned, kinds = redact(post.body)
    if kinds:
        if post.kind == "issue":
            github.edit_issue(number, cleaned)
        else:
            github.edit_comment(post.id, cleaned)
        result.redacted = kinds
        add("privacy")
        say(f"privacy:{post.kind}-{post.id}-{hashlib.sha256(post.body.encode()).hexdigest()[:12]}", PRIVACY.format(kinds=joined(kinds)))
    for url in attachments(cleaned):
        data = github.download(url)
        if data is None:
            continue
        name = url.rsplit("/", 1)[-1]
        _, file_kinds = redact(attached_text(name, data))
        if file_kinds:
            add("privacy")
            text = PRIVACY_FILE.format(name=name, kinds=joined(file_kinds), author=post.author)
            say(f"privacy-file:{hashlib.sha256(url.encode()).hexdigest()[:12]}", text)

    # The setup: from the issue and its author's comments.
    body = cleaned if post.kind == "issue" else issue.get("body") or ""
    texts = [body]
    for comment in comments:
        if comment["user"]["login"] == author and not is_ours(comment) and comment.get("id") != post.id:
            texts.append(comment.get("body") or "")
    if post.kind == "comment" and post.author == author:
        texts.append(cleaned)
    found = setup([text for text in texts if text], table)

    if found.model:
        add(f"router: {found.model}"[:50])
        if not found.tested:
            add("untested router")

    if labels & PROBLEM_LABELS:
        waiting = "needs info" in labels
        answered = post.kind == "comment" and post.author == author
        if found.has_report or (found.model and found.version) or answered:
            remove("needs info")
            # Closed by stale.yml as unanswered: the answer opens it again.
            if waiting and answered and issue.get("state") == "closed" and issue.get("state_reason") == "not_planned":
                github.reopen(number)
                result.reopened = True
        elif "needs-info" not in markers:
            add("needs info")
            say("needs-info", NEEDS_INFO)

    if found.version:
        latest = github.latest_release()
        if latest and re.fullmatch(r"v?\d+(?:\.\d+)*", latest) and found.version < version_tuple(latest):
            version = ".".join(map(str, found.version))
            say("update", UPDATE.format(version=version, latest=latest.lstrip("v")))
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--dry-run", action="store_true", help="print what it would do, and change nothing")
    arguments = parser.parse_args()
    event_name = os.environ.get("GITHUB_EVENT_NAME", "")
    path = os.environ.get("GITHUB_EVENT_PATH")
    if event_name not in ("issues", "issue_comment") or not path:
        print(f"Nothing to do for {event_name or 'no event'}.")
        return 0
    event = json.loads(Path(path).read_text())
    github = GitHub(os.environ.get("GITHUB_TOKEN", ""), os.environ["GITHUB_REPOSITORY"], dry_run=arguments.dry_run)
    result = triage(event_name, event, github, routers(OVERVIEW.read_text()))
    print(
        f"#{event['issue']['number']}: labels +{result.labels_added} -{result.labels_removed}, "
        f"comments {result.comments}, removed {result.redacted}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

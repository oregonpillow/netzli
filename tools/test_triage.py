#!/usr/bin/env python3
"""Tests for tools/triage.py, with sample issues and a GitHub that keeps what it's asked to do (07 › P10.4).

python3 tools/test_triage.py
"""

import io
import re
import sys
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import triage  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
TABLE = triage.routers((ROOT / "docs" / "00-overview.md").read_text())
BOT = {"login": "github-actions[bot]"}

REPORT = """### What happened?

Live shows no speeds.

### Netzli's report

```text
Netzli report
Netzli: {version} (310), German, Advanced mode on, Live updates Normal, 1 router
iPhone: iPhone15,2, iOS 27.2, Wi-Fi, local network allowed
Router: {model}, firmware 15.21.34, hardware 1.0, by its name, HTTPS, connected
Went wrong:
- 2 min ago: password: wrong password
- 1 h ago, 3 times: change wifi.set_enabled: refused, HTTP 500, router error 196618
```

### Without the report

_No response_

### Privacy

- [X] I left out passwords, Wi-Fi names, device names, addresses and my settings."""

PLANTED = {
    "mac": "A4:83:E7:11:22:33",
    "mac-dashes": "a4-83-e7-44-55-66",
    "ipv4": "85.195.200.17",
    "ipv6": "2a02:1210:4e2f:9a00:a683:e7ff:fe11:2233",
    "prefix": "2a02:1210:4e2f:9a00::",
    "link-local": "fe80::a683:e7ff:fe11:2233",
    "email": "anna.mueller@bluewin.ch",
    "key": "q2D2y3b1kX9wRo0hZzI1d7ZrXlmBf3l4w5eT6u7v8w0=",
    "public-key": "BwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyAhIiMkJSY=",
    "password": "hunter2!",
    "endpoint": "anna-home.dyndns.org:51820",
}

PRIVATE_POST = f"""My router's MAC is {PLANTED["mac"]} and the TV's {PLANTED["mac-dashes"]}.
Public address {PLANTED["ipv4"]}, IPv6 {PLANTED["ipv6"]}, prefix {PLANTED["prefix"]}/56, and {PLANTED["link-local"]}.
Mail me at {PLANTED["email"]}. The Wi-Fi password: {PLANTED["password"]}
The VPN device's key is {PLANTED["public-key"]}.

[Interface]
PrivateKey = {PLANTED["key"]}
Address = 10.8.0.2/32

[Peer]
PublicKey = {PLANTED["key"]}
Endpoint = {PLANTED["endpoint"]}
"""

# What's fine: the stand-ins of Netzli's file, private addresses, versions, times and examples.
SAFE_POST = """Router at 192.168.1.1, a device at 10.0.0.5, the stand-ins 02:00:00:00:00:01, 192.0.2.7, 203.0.113.1,
2001:db8::1, fd00::1, fe80::1, ff02::1, ::1 and user1@example.com. Firmware 15.21.34, hardware 10.1.1.2, version
4.3.2.1, at 08:30:00, netmask 255.255.255.0, git@github.com:oregonpillow/netzli.git, the password: <hidden>, and a
key AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=. Swift's Settings::About and @MainActor.
- 2 min ago: password: wrong password"""


class FakeGitHub:
    """Keeps what triage asks of GitHub."""

    def __init__(self, comments=None, latest="v1.0.0", files=None):
        self.stored = list(comments or [])
        self.latest = latest
        self.files = files or {}
        self.calls = []

    def comments(self, number):
        return list(self.stored)

    def add_labels(self, number, labels):
        self.calls.append(("add", tuple(labels)))

    def remove_label(self, number, label):
        self.calls.append(("remove", label))

    def comment(self, number, text):
        self.calls.append(("comment", text))
        self.stored.append({"id": 9000 + len(self.stored), "user": BOT, "body": text})

    def edit_issue(self, number, body):
        self.calls.append(("edit issue", body))

    def edit_comment(self, comment_id, body):
        self.calls.append(("edit comment", comment_id, body))

    def reopen(self, number):
        self.calls.append(("reopen", number))

    def latest_release(self):
        return self.latest

    def download(self, url):
        return self.files.get(url)

    def posted(self):
        return [call[1] for call in self.calls if call[0] == "comment"]


def issue(body, labels=("bug", "needs triage"), number=7, author="anna", **extra):
    return {"number": number, "user": {"login": author}, "body": body, "labels": [{"name": name} for name in labels], **extra}


def opened(body, **arguments):
    return "issues", {"action": "opened", "issue": issue(body, **arguments)}


def commented(body, author="anna", comment_id=501, **arguments):
    return "issue_comment", {
        "action": "created",
        "issue": issue(arguments.pop("issue_body", REPORT.format(version="1.0.0", model="IB4-00")), **arguments),
        "comment": {"id": comment_id, "user": {"login": author}, "body": body},
    }


class TableTests(unittest.TestCase):
    def test_routers(self):
        by_class = {router.product_class: router for router in TABLE if router.product_class}
        self.assertTrue(by_class["IB4-00"].tested)
        self.assertTrue(by_class["IB5-P-00"].tested)
        self.assertFalse(by_class["SG2-NP-00"].tested)
        self.assertIn("Internet Box 5", [router.name for router in TABLE])
        self.assertIn("Internet Box 3", [router.name for router in TABLE])

    def test_forms_keep_their_ids(self):
        """The app fills in `report`; the forms for problems have the report and `setup`."""
        for name in ("bug.yml", "router.yml"):
            text = (ROOT / ".github" / "ISSUE_TEMPLATE" / name).read_text()
            self.assertIn("id: report", text, name)
            self.assertIn("id: setup", text, name)
            self.assertIn('labels: ["', text, name)


class SetupTests(unittest.TestCase):
    def test_from_the_report(self):
        found = triage.setup([REPORT.format(version="1.0.0", model="SG2-NP-00")], TABLE)
        self.assertEqual(found.model, "SG2-NP-00")
        self.assertEqual(found.version, (1, 0, 0))
        self.assertTrue(found.has_report)
        self.assertFalse(found.tested)

    def test_from_what_people_write(self):
        for text, model, version in [
            ("Internet-Box 4, Netzli 1.0.0 (310)", "IB4-00", (1, 0, 0)),
            ("I have an Internet Box 5 Pro.", "IB5-P-00", None),
            ("internet-box 5 with netzli 1.1", "Internet Box 5", (1, 1, 0)),
            ("My IB4-00 and Netzli v1.0.2", "IB4-00", (1, 0, 2)),
        ]:
            found = triage.setup([text], TABLE)
            self.assertEqual((found.model, found.version), (model, version), text)
            self.assertFalse(found.has_report)

    def test_no_router_yet(self):
        found = triage.setup(["Netzli report\nNetzli: 1.0.0 (310), English\nRouter: none yet\n"], TABLE)
        self.assertIsNone(found.model)
        self.assertEqual(found.version, (1, 0, 0))

    def test_versions(self):
        self.assertEqual(triage.version_tuple("v1.0"), (1, 0, 0))
        self.assertLess(triage.version_tuple("1.0.0"), triage.version_tuple("v1.0.1"))


class PrivacyTests(unittest.TestCase):
    def test_removes_what_looks_private(self):
        cleaned, kinds = triage.redact(PRIVATE_POST)
        for name, value in PLANTED.items():
            self.assertNotIn(value, cleaned, name)
        self.assertNotIn("a4:83:e7", cleaned.lower())
        self.assertIn("Address = 10.8.0.2/32", cleaned, "private addresses stay")
        self.assertEqual(
            set(kinds),
            {
                "a MAC address",
                "a public IP address",
                "an IPv6 address",
                "an e-mail address",
                "a WireGuard key",
                "a WireGuard configuration",
                "a password",
            },
        )

    def test_keeps_what_is_fine(self):
        cleaned, kinds = triage.redact(SAFE_POST)
        self.assertEqual(kinds, [])
        self.assertEqual(cleaned, SAFE_POST)

    def test_keeps_the_report(self):
        report = REPORT.format(version="1.0.0", model="IB5-P-00")
        self.assertEqual(triage.redact(report), (report, []))

    def test_netzli_file_of_the_routers_answers(self):
        """The stand-ins of `Fixture.forReport()` (02 › Problem reports) pass."""
        sample = """{"model": "IB5-P-00", "entries": [{"answer": {"status": {"Key": "02:00:00:00:00:0A",
        "IPAddress": "192.0.2.14", "IPv6Address": "2001:db8::3", "LLA": "fe80::2", "ULA": "fd00::1",
        "ExternalIPAddress": "203.0.113.1", "SerialNumber": "SN0000000001", "PublicKey":
        "AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=", "PreSharedKey": "<hidden>", "Mail": "user2@example.com",
        "UUID": "00000000-0000-0000-0000-000000000001", "HardwareVersion": "10.1.1.2", "Name": "<removed>"}}}]}"""
        self.assertEqual(triage.redact(sample)[1], [])

    def test_attachments(self):
        text = (
            "Here: [netzli-IB5-P-00-15.21.34.json](https://github.com/user-attachments/files/123/netzli-IB5-P-00.json) "
            "and https://github.com/oregonpillow/netzli/files/456/log.txt and a picture "
            "https://github.com/user-attachments/assets/789 and from Netzli "
            "[netzli-IB5-P-00-15.21.34.zip](https://github.com/user-attachments/files/124/netzli-IB5-P-00-15.21.34.zip)"
        )
        self.assertEqual(
            triage.attachments(text),
            [
                "https://github.com/user-attachments/files/123/netzli-IB5-P-00.json",
                "https://github.com/oregonpillow/netzli/files/456/log.txt",
                "https://github.com/user-attachments/files/124/netzli-IB5-P-00-15.21.34.zip",
            ],
        )

    def test_attached_text(self):
        def zipped(*files):
            data = io.BytesIO()
            with zipfile.ZipFile(data, "w", zipfile.ZIP_DEFLATED) as archive:
                for name, content in files:
                    archive.writestr(name, content)
            return data.getvalue()

        self.assertEqual(triage.attached_text("log.txt", "grüezi".encode()), "grüezi")
        zip_file = zipped(("netzli-IB4-00.json", '{"Key": "02:00:00:00:00:01"}'), ("notes/more.txt", "and more"))
        self.assertEqual(triage.attached_text("netzli-IB4-00.zip", zip_file), '{"Key": "02:00:00:00:00:01"}\nand more')
        self.assertEqual(triage.attached_text("broken.zip", b"PK\x03\x04 not really"), "")
        big = zipped(("big.txt", "a" * (triage.MAX_ATTACHMENT + 5)))
        self.assertEqual(len(triage.attached_text("big.zip", big)), triage.MAX_ATTACHMENT, "at most 10 MB, unzipped")


class TriageTests(unittest.TestCase):
    def run_triage(self, event, github=None):
        github = github or FakeGitHub()
        result = triage.triage(*event, github, TABLE)
        return github, result

    def test_a_problem_from_the_app(self):
        github, result = self.run_triage(opened(REPORT.format(version="1.0.0", model="IB4-00")))
        self.assertEqual(github.calls, [("add", ("router: IB4-00",))])
        self.assertEqual(result.comments, [])

    def test_an_untested_router(self):
        github, _ = self.run_triage(opened(REPORT.format(version="1.0.0", model="SG2-NP-00")))
        self.assertEqual(github.calls, [("add", ("router: SG2-NP-00",)), ("add", ("untested router",))])
        github, _ = self.run_triage(opened(REPORT.format(version="1.0.0", model="IB5-P-00")))
        self.assertEqual(github.calls, [("add", ("router: IB5-P-00",))])

    def test_an_older_version_asks_once(self):
        github = FakeGitHub(latest="v1.1.0")
        event = opened(REPORT.format(version="1.0.0", model="IB4-00"))
        self.run_triage(event, github)
        self.run_triage(("issues", {"action": "edited", "issue": event[1]["issue"]}), github)
        posted = github.posted()
        self.assertEqual(len(posted), 1)
        self.assertIn("This is Netzli 1.0.0, and the latest is 1.1.0.", posted[0])

    def test_before_the_first_release(self):
        github, result = self.run_triage(opened(REPORT.format(version="1.0.0", model="IB4-00")), FakeGitHub(latest=None))
        self.assertEqual(result.comments, [])

    def test_needs_info_once_then_an_answer_removes_it(self):
        github = FakeGitHub()
        body = "### What happened?\n\nIt doesn't work.\n\n### Without the report\n\n_No response_"
        _, result = self.run_triage(opened(body), github)
        self.assertEqual(result.labels_added, ["needs info"])
        self.assertEqual(result.comments, ["needs-info"])
        self.assertIn("Report a problem", github.posted()[0])

        # Edited, still without: no second comment.
        _, result = self.run_triage(opened(body, labels=("bug", "needs info")), github)
        self.assertEqual((result.labels_added, result.comments), ([], []))

        # Someone else's comment isn't an answer.
        _, result = self.run_triage(commented("Same here", author="bob", issue_body=body, labels=("bug", "needs info")), github)
        self.assertEqual(result.labels_removed, [])

        # The author's is, even without the report; the label doesn't come back.
        _, result = self.run_triage(commented("It's an Internet-Box 3", issue_body=body, labels=("bug", "needs info")), github)
        self.assertEqual(result.labels_removed, ["needs info"])
        self.assertIn("router: Internet Box 3", result.labels_added)
        _, result = self.run_triage(opened(body, labels=("bug",)), github)
        self.assertNotIn("needs info", result.labels_added)

    def test_an_answer_opens_it_again(self):
        body = "### What happened?\n\nNo speeds."
        event = commented("Internet-Box 4, Netzli 1.0.0", issue_body=body, labels=("bug", "needs info"))
        event[1]["issue"].update(state="closed", state_reason="not_planned")
        github, result = self.run_triage(event)
        self.assertTrue(result.reopened)
        self.assertIn(("reopen", 7), github.calls)

        # Not one the owner closed, or someone else's comment.
        event = commented("Same here", author="bob", issue_body=body, labels=("bug", "needs info"))
        event[1]["issue"].update(state="closed", state_reason="not_planned")
        self.assertFalse(self.run_triage(event)[1].reopened)
        event = commented("Thanks", issue_body=body, labels=("bug", "needs info"))
        event[1]["issue"].update(state="closed", state_reason="completed")
        self.assertFalse(self.run_triage(event)[1].reopened)

    def test_the_report_in_a_comment(self):
        body = "### What happened?\n\nNo speeds."
        github, result = self.run_triage(
            commented(REPORT.format(version="1.0.0", model="IB4-00"), issue_body=body, labels=("bug", "needs info"))
        )
        self.assertEqual(result.labels_removed, ["needs info"])
        self.assertEqual(result.labels_added, ["router: IB4-00"])

    def test_ideas_need_no_report(self):
        _, result = self.run_triage(opened("### The idea\n\nDark mode", labels=("enhancement", "needs triage")))
        self.assertEqual((result.labels_added, result.comments), ([], []))

    def test_a_private_issue(self):
        github, result = self.run_triage(opened(PRIVATE_POST))
        edits = [call for call in github.calls if call[0] == "edit issue"]
        self.assertEqual(len(edits), 1)
        for value in PLANTED.values():
            self.assertNotIn(value, edits[0][1])
        self.assertIn("privacy", result.labels_added)
        comment = next(text for text in github.posted() if "netzli-triage:privacy:" in text)
        for value in PLANTED.values():
            self.assertNotIn(value, comment)
        self.assertIn("@oregonpillow", comment)
        self.assertIn("a MAC address", comment)

    def test_a_private_comment(self):
        github, result = self.run_triage(commented(f"Here's mine: {PLANTED['mac']}", author="bob", comment_id=77))
        self.assertIn(("edit comment", 77, "Here's mine: [removed]"), github.calls)
        self.assertIn("privacy", result.labels_added)

    def test_an_attached_file(self):
        url = "https://github.com/user-attachments/files/1/netzli-IB4-00-15.21.36.json"
        private = f'{{"Key": "{PLANTED["mac"]}"}}'.encode()
        safe = b'{"Key": "02:00:00:00:00:01", "IPAddress": "192.0.2.1"}'
        github, result = self.run_triage(commented(f"The file: {url}", comment_id=78), FakeGitHub(files={url: private}))
        self.assertIn("privacy", result.labels_added)
        comment = github.posted()[0]
        self.assertIn("netzli-IB4-00-15.21.36.json", comment)
        self.assertNotIn(PLANTED["mac"], comment)
        self.assertFalse([call for call in github.calls if call[0].startswith("edit")])

        github, result = self.run_triage(commented(f"The file: {url}", comment_id=79), FakeGitHub(files={url: safe}))
        self.assertNotIn("privacy", result.labels_added)

    def test_an_attached_zip(self):
        url = "https://github.com/user-attachments/files/2/netzli-IB4-00-15.21.36.zip"

        def zipped(content):
            data = io.BytesIO()
            with zipfile.ZipFile(data, "w", zipfile.ZIP_DEFLATED) as archive:
                archive.writestr("netzli-IB4-00-15.21.36.json", content)
            return data.getvalue()

        private = zipped(f'{{"Key": "{PLANTED["mac"]}"}}')
        github, result = self.run_triage(commented(f"The file: {url}", comment_id=80), FakeGitHub(files={url: private}))
        self.assertIn("privacy", result.labels_added)
        comment = github.posted()[0]
        self.assertIn("netzli-IB4-00-15.21.36.zip", comment)
        self.assertNotIn(PLANTED["mac"], comment)

        safe = zipped('{"Key": "02:00:00:00:00:01", "IPAddress": "192.0.2.1"}')
        github, result = self.run_triage(commented(f"The file: {url}", comment_id=81), FakeGitHub(files={url: safe}))
        self.assertNotIn("privacy", result.labels_added)

    def test_pull_requests_are_left_alone(self):
        event = commented(PRIVATE_POST)
        event[1]["issue"]["pull_request"] = {"url": "…"}
        github, _ = self.run_triage(event)
        self.assertEqual(github.calls, [])

    def test_comments_are_marked(self):
        github = FakeGitHub()
        self.run_triage(opened("### What happened?\n\nNothing works."), github)
        self.assertTrue(all(re.search(r"<!-- netzli-triage:[^ ]+ -->$", text) for text in github.posted()))


if __name__ == "__main__":
    unittest.main()

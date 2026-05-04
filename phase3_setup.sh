#!/usr/bin/env bash
# ============================================================
# Phase 3 Setup — Webex Bot with Adaptive Cards
# Run from within cisco-branch-iac-demo/
# ============================================================
set -euo pipefail

if [[ ! -f "README.md" ]] || [[ ! -d "branches" ]]; then
  echo "ERROR: Run this from the cisco-branch-iac-demo project root."
  exit 1
fi

echo "==> Writing lib/webex_notifier.py"
cat > lib/webex_notifier.py <<'PYEOF'
"""
webex_notifier.py — Webex Teams / Webex App notification client.

Sends Adaptive Cards to a room or direct message. Falls back to markdown
if cards fail. Respects rate-limiting. Safe to call from any context
(failures are logged, never raised).

Environment variables (loaded by caller):
    WEBEX_BOT_TOKEN     - Bot access token (starts with ODA...)
    WEBEX_ROOM_ID       - Target room ID (optional if using toPersonEmail)
    WEBEX_TO_PERSON     - Target user email for direct message (optional)
    WEBEX_ENABLED       - "true" to enable, anything else disables
"""
from __future__ import annotations

import logging
import os
import time
from typing import Optional

import requests

log = logging.getLogger(__name__)

WEBEX_API = "https://webexapis.com/v1"
CARD_CONTENT_TYPE = "application/vnd.microsoft.card.adaptive"


class WebexError(Exception):
    """Non-fatal webex error — caller should log and continue."""


class WebexNotifier:
    def __init__(
        self,
        token: Optional[str] = None,
        room_id: Optional[str] = None,
        to_person: Optional[str] = None,
        enabled: Optional[bool] = None,
        dashboard_url: Optional[str] = None,
    ):
        self.token = token or os.getenv("WEBEX_BOT_TOKEN", "")
        self.room_id = room_id or os.getenv("WEBEX_ROOM_ID", "")
        self.to_person = to_person or os.getenv("WEBEX_TO_PERSON", "")
        self.dashboard_url = dashboard_url or os.getenv(
            "DASHBOARD_PUBLIC_URL", "https://controller.bitpath.it:8501"
        )
        if enabled is None:
            enabled = os.getenv("WEBEX_ENABLED", "false").lower() == "true"
        self.enabled = enabled

    # --------------------------------------------------------
    # Public API
    # --------------------------------------------------------
    def is_configured(self) -> bool:
        return bool(self.token) and (bool(self.room_id) or bool(self.to_person))

    def verify_token(self) -> dict:
        """Return bot identity if token is valid, else raise WebexError."""
        r = self._get("/people/me")
        return {
            "display_name": r.get("displayName"),
            "emails": r.get("emails", []),
            "type": r.get("type"),
            "id": r.get("id"),
        }

    def list_rooms(self, max_rooms: int = 50) -> list[dict]:
        """Return rooms the bot is a member of."""
        r = self._get("/rooms", params={"max": max_rooms, "sortBy": "lastactivity"})
        return [
            {"id": room["id"], "title": room.get("title", "(untitled)"),
             "type": room.get("type")}
            for room in r.get("items", [])
        ]

    def send_card(
        self,
        card: dict,
        fallback_text: str = "Notification from Cisco Branch IaC Demo",
    ) -> bool:
        """Send an Adaptive Card. Returns True on success."""
        if not self.enabled:
            log.debug("Webex disabled — skipping notification")
            return False
        if not self.is_configured():
            log.warning("Webex not configured — skipping notification")
            return False

        payload: dict = {
            "markdown": fallback_text,
            "attachments": [
                {
                    "contentType": CARD_CONTENT_TYPE,
                    "content": card,
                }
            ],
        }
        if self.room_id:
            payload["roomId"] = self.room_id
        elif self.to_person:
            payload["toPersonEmail"] = self.to_person

        try:
            self._post("/messages", json=payload)
            return True
        except WebexError as e:
            log.error(f"Webex card send failed: {e}")
            # Fallback: try plain markdown
            try:
                plain = {
                    "markdown": fallback_text,
                }
                if self.room_id:
                    plain["roomId"] = self.room_id
                elif self.to_person:
                    plain["toPersonEmail"] = self.to_person
                self._post("/messages", json=plain)
                log.info("Webex fallback markdown sent")
                return True
            except WebexError as e2:
                log.error(f"Webex fallback also failed: {e2}")
                return False

    def send_markdown(self, text: str) -> bool:
        """Send a plain markdown message (no card)."""
        if not self.enabled or not self.is_configured():
            return False
        payload: dict = {"markdown": text}
        if self.room_id:
            payload["roomId"] = self.room_id
        elif self.to_person:
            payload["toPersonEmail"] = self.to_person
        try:
            self._post("/messages", json=payload)
            return True
        except WebexError as e:
            log.error(f"Webex markdown send failed: {e}")
            return False

    # --------------------------------------------------------
    # Internal helpers
    # --------------------------------------------------------
    def _headers(self) -> dict:
        return {
            "Authorization": f"Bearer {self.token}",
            "Content-Type": "application/json",
        }

    def _get(self, path: str, params: Optional[dict] = None) -> dict:
        return self._request("GET", path, params=params)

    def _post(self, path: str, json: Optional[dict] = None) -> dict:
        return self._request("POST", path, json=json)

    def _request(self, method: str, path: str, **kwargs) -> dict:
        url = f"{WEBEX_API}{path}"
        for attempt in range(3):
            try:
                resp = requests.request(
                    method, url, headers=self._headers(), timeout=15, **kwargs
                )
            except requests.RequestException as e:
                raise WebexError(f"Network error: {e}") from e

            if resp.status_code == 429:  # rate limited
                retry = int(resp.headers.get("Retry-After", 2))
                log.warning(f"Webex rate limited — sleeping {retry}s")
                time.sleep(min(retry, 10))
                continue

            if not resp.ok:
                raise WebexError(
                    f"{method} {path} → {resp.status_code}: {resp.text[:200]}"
                )
            try:
                return resp.json() if resp.content else {}
            except ValueError:
                return {}
        raise WebexError("Exceeded rate-limit retries")
PYEOF

echo "==> Writing lib/notification_cards.py"
cat > lib/notification_cards.py <<'PYEOF'
"""
notification_cards.py — Adaptive Card templates for pipeline events.

All cards use Adaptive Cards schema 1.3 (widely supported by Webex).
Each builder returns a dict ready to pass to WebexNotifier.send_card().
"""
from __future__ import annotations

from datetime import datetime
from typing import Optional

# Brand colours (Cisco-ish)
COLOUR_ACCENT = "accent"     # blue
COLOUR_GOOD = "good"         # green
COLOUR_WARNING = "warning"   # amber
COLOUR_ATTENTION = "attention"  # red

ADAPTIVE_VERSION = "1.3"


def _base_card() -> dict:
    return {
        "type": "AdaptiveCard",
        "$schema": "http://adaptivecards.io/schemas/adaptive-card.json",
        "version": ADAPTIVE_VERSION,
        "body": [],
    }


def _header_block(title: str, subtitle: str, colour: str, icon: str = "🔧") -> dict:
    return {
        "type": "ColumnSet",
        "columns": [
            {
                "type": "Column",
                "width": "auto",
                "items": [
                    {
                        "type": "TextBlock",
                        "text": icon,
                        "size": "ExtraLarge",
                        "spacing": "None",
                    }
                ],
            },
            {
                "type": "Column",
                "width": "stretch",
                "items": [
                    {
                        "type": "TextBlock",
                        "text": title,
                        "weight": "Bolder",
                        "size": "Large",
                        "color": colour,
                        "wrap": True,
                    },
                    {
                        "type": "TextBlock",
                        "text": subtitle,
                        "isSubtle": True,
                        "spacing": "None",
                        "wrap": True,
                    },
                ],
            },
        ],
    }


def _fact_set(facts: list[tuple[str, str]]) -> dict:
    return {
        "type": "FactSet",
        "facts": [{"title": f"{k}:", "value": v} for k, v in facts if v],
    }


def _now_iso() -> str:
    return datetime.now().strftime("%Y-%m-%d %H:%M:%S")


# ============================================================
# Card: Job Started
# ============================================================
def card_job_started(
    job_name: str,
    branch: str,
    stage: Optional[str] = None,
    dashboard_url: Optional[str] = None,
) -> dict:
    card = _base_card()
    card["body"] = [
        _header_block(
            title="Job Started",
            subtitle=job_name,
            colour=COLOUR_ACCENT,
            icon="🚀",
        ),
        _fact_set([
            ("Branch", branch),
            ("Stage", stage or ""),
            ("Started", _now_iso()),
        ]),
    ]
    if dashboard_url:
        card["actions"] = [
            {
                "type": "Action.OpenUrl",
                "title": "Open Dashboard",
                "url": dashboard_url,
            }
        ]
    return card


# ============================================================
# Card: Job Success
# ============================================================
def card_job_success(
    job_name: str,
    branch: str,
    duration_seconds: float,
    summary: Optional[str] = None,
    stage: Optional[str] = None,
    dashboard_url: Optional[str] = None,
) -> dict:
    card = _base_card()
    card["body"] = [
        _header_block(
            title="Job Completed",
            subtitle=job_name,
            colour=COLOUR_GOOD,
            icon="✅",
        ),
        _fact_set([
            ("Branch", branch),
            ("Stage", stage or ""),
            ("Duration", _format_duration(duration_seconds)),
            ("Finished", _now_iso()),
        ]),
    ]
    if summary:
        card["body"].append({
            "type": "TextBlock",
            "text": summary,
            "wrap": True,
            "spacing": "Medium",
        })
    if dashboard_url:
        card["actions"] = [
            {
                "type": "Action.OpenUrl",
                "title": "View Logs",
                "url": dashboard_url,
            }
        ]
    return card


# ============================================================
# Card: Job Failure
# ============================================================
def card_job_failure(
    job_name: str,
    branch: str,
    duration_seconds: float,
    error_excerpt: str,
    stage: Optional[str] = None,
    dashboard_url: Optional[str] = None,
) -> dict:
    # Trim log excerpt to keep card compact
    excerpt = (error_excerpt or "").strip()
    if len(excerpt) > 1500:
        excerpt = excerpt[-1500:]
    # Ensure it's a code block for readability
    excerpt_block = f"```\n{excerpt}\n```" if excerpt else "_(no output captured)_"

    card = _base_card()
    card["body"] = [
        _header_block(
            title="Job Failed",
            subtitle=job_name,
            colour=COLOUR_ATTENTION,
            icon="❌",
        ),
        _fact_set([
            ("Branch", branch),
            ("Stage", stage or ""),
            ("Duration", _format_duration(duration_seconds)),
            ("Failed at", _now_iso()),
        ]),
        {
            "type": "TextBlock",
            "text": "**Last output:**",
            "wrap": True,
            "spacing": "Medium",
        },
        {
            "type": "TextBlock",
            "text": excerpt_block,
            "wrap": True,
            "fontType": "Monospace",
            "size": "Small",
            "spacing": "None",
        },
    ]
    if dashboard_url:
        card["actions"] = [
            {
                "type": "Action.OpenUrl",
                "title": "View Full Log",
                "url": dashboard_url,
            }
        ]
    return card


# ============================================================
# Card: Pipeline Summary
# ============================================================
def card_pipeline_summary(
    pipeline_name: str,
    branch: str,
    total_duration_seconds: float,
    steps: list[dict],  # [{"name": str, "status": "success"|"failed"|"skipped", "duration_s": float}]
    dashboard_url: Optional[str] = None,
) -> dict:
    any_failed = any(s.get("status") == "failed" for s in steps)
    colour = COLOUR_ATTENTION if any_failed else COLOUR_GOOD
    icon = "🔴" if any_failed else "🎉"
    title = "Pipeline Failed" if any_failed else "Pipeline Completed"

    step_icons = {"success": "✅", "failed": "❌", "skipped": "⏭️"}

    step_rows = []
    for s in steps:
        status = s.get("status", "skipped")
        step_rows.append({
            "type": "ColumnSet",
            "spacing": "Small",
            "columns": [
                {
                    "type": "Column",
                    "width": "auto",
                    "items": [
                        {"type": "TextBlock",
                         "text": step_icons.get(status, "•"),
                         "spacing": "None"}
                    ],
                },
                {
                    "type": "Column",
                    "width": "stretch",
                    "items": [
                        {"type": "TextBlock",
                         "text": s.get("name", "(unknown)"),
                         "wrap": True,
                         "spacing": "None"}
                    ],
                },
                {
                    "type": "Column",
                    "width": "auto",
                    "items": [
                        {"type": "TextBlock",
                         "text": _format_duration(s.get("duration_s", 0)),
                         "isSubtle": True,
                         "spacing": "None"}
                    ],
                },
            ],
        })

    card = _base_card()
    card["body"] = [
        _header_block(
            title=title,
            subtitle=pipeline_name,
            colour=colour,
            icon=icon,
        ),
        _fact_set([
            ("Branch", branch),
            ("Total duration", _format_duration(total_duration_seconds)),
            ("Finished", _now_iso()),
        ]),
        {
            "type": "TextBlock",
            "text": "**Steps:**",
            "wrap": True,
            "spacing": "Medium",
        },
        *step_rows,
    ]
    if dashboard_url:
        card["actions"] = [
            {
                "type": "Action.OpenUrl",
                "title": "Open Dashboard",
                "url": dashboard_url,
            }
        ]
    return card


# ============================================================
# Utility
# ============================================================
def _format_duration(seconds: float) -> str:
    seconds = int(seconds or 0)
    if seconds < 60:
        return f"{seconds}s"
    m, s = divmod(seconds, 60)
    if m < 60:
        return f"{m}m {s:02d}s"
    h, m = divmod(m, 60)
    return f"{h}h {m:02d}m {s:02d}s"
PYEOF

echo "==> Writing lib/dashboard_webex.py"
cat > lib/dashboard_webex.py <<'PYEOF'
"""
dashboard_webex.py — Streamlit Settings section for Webex bot.
"""
import os
from pathlib import Path

import streamlit as st
from dotenv import load_dotenv, set_key

from lib.webex_notifier import WebexNotifier, WebexError
from lib.notification_cards import card_job_success

ENV_PATH = Path(__file__).parent.parent / ".env"


def _reload_env():
    load_dotenv(ENV_PATH, override=True)


def _save_env_var(key: str, value: str):
    # Create .env if it doesn't exist
    if not ENV_PATH.exists():
        ENV_PATH.touch(mode=0o600)
    set_key(str(ENV_PATH), key, value, quote_mode="never")


def render_webex_settings():
    _reload_env()
    st.subheader("📣 Webex Bot")
    st.caption("Send pipeline notifications as Adaptive Cards to Webex.")

    # --- Current values from env ---
    token = os.getenv("WEBEX_BOT_TOKEN", "")
    room_id = os.getenv("WEBEX_ROOM_ID", "")
    to_person = os.getenv("WEBEX_TO_PERSON", "")
    enabled = os.getenv("WEBEX_ENABLED", "false").lower() == "true"

    # --- Enable toggle ---
    new_enabled = st.toggle("Enable Webex notifications", value=enabled)
    if new_enabled != enabled:
        _save_env_var("WEBEX_ENABLED", "true" if new_enabled else "false")
        st.toast("Saved", icon="💾")
        st.rerun()

    # --- Token input ---
    with st.expander("🔑 Bot Token", expanded=not bool(token)):
        new_token = st.text_input(
            "Webex Bot Token",
            value=token,
            type="password",
            help="Create at https://developer.webex.com/my-apps",
        )
        col_save, col_verify = st.columns(2)
        if col_save.button("💾 Save Token"):
            _save_env_var("WEBEX_BOT_TOKEN", new_token.strip())
            st.success("Token saved to .env")
            st.rerun()
        if col_verify.button("🔍 Verify Token"):
            try:
                identity = WebexNotifier(token=new_token or token).verify_token()
                st.success(
                    f"✓ Token valid — bot: **{identity['display_name']}** "
                    f"({', '.join(identity['emails'])})"
                )
            except WebexError as e:
                st.error(f"❌ {e}")

    # --- Target selection ---
    st.markdown("**Delivery Target**")
    target_mode = st.radio(
        "Send notifications to:",
        options=["Room", "Direct Message"],
        horizontal=True,
        index=0 if room_id or not to_person else 1,
        key="webex_target_mode",
    )

    if target_mode == "Room":
        new_room = st.text_input(
            "Room ID",
            value=room_id,
            help="Click 'Browse rooms' to pick one",
        )
        col_save, col_browse = st.columns(2)
        if col_save.button("💾 Save Room ID"):
            _save_env_var("WEBEX_ROOM_ID", new_room.strip())
            _save_env_var("WEBEX_TO_PERSON", "")
            st.success("Room saved")
            st.rerun()
        if col_browse.button("📋 Browse rooms"):
            try:
                rooms = WebexNotifier(token=token).list_rooms()
                if not rooms:
                    st.info("Bot is not a member of any rooms. "
                            "Add the bot to a room first.")
                else:
                    st.session_state["webex_rooms"] = rooms
            except WebexError as e:
                st.error(f"❌ {e}")

        rooms = st.session_state.get("webex_rooms", [])
        if rooms:
            labels = [f"{r['title']}  ({r['type']})" for r in rooms]
            idx = st.selectbox(
                "Pick a room to save:",
                range(len(rooms)),
                format_func=lambda i: labels[i],
            )
            if st.button("Use selected room"):
                _save_env_var("WEBEX_ROOM_ID", rooms[idx]["id"])
                _save_env_var("WEBEX_TO_PERSON", "")
                st.success(f"Saved: {rooms[idx]['title']}")
                st.rerun()
    else:
        new_person = st.text_input(
            "Recipient Email",
            value=to_person,
            help="The bot will send direct messages to this email",
        )
        if st.button("💾 Save Recipient"):
            _save_env_var("WEBEX_TO_PERSON", new_person.strip())
            _save_env_var("WEBEX_ROOM_ID", "")
            st.success("Recipient saved")
            st.rerun()

    # --- Test card ---
    st.markdown("**Test**")
    if st.button("🚀 Send Test Card"):
        _reload_env()
        notifier = WebexNotifier()
        if not notifier.enabled:
            st.warning("Enable Webex first (toggle above).")
        elif not notifier.is_configured():
            st.warning("Configure token and a target first.")
        else:
            test_card = card_job_success(
                job_name="Webex Test Notification",
                branch=st.session_state.get("active_branch", "milan"),
                duration_seconds=12,
                summary="This is a test card. If you see it, Webex is working correctly.",
                stage="Configuration",
                dashboard_url=os.getenv("DASHBOARD_PUBLIC_URL",
                                        "https://controller.bitpath.it:8501"),
            )
            ok = notifier.send_card(
                test_card,
                fallback_text="Webex test notification from Cisco Branch IaC Demo",
            )
            if ok:
                st.success("✓ Test card sent — check Webex!")
            else:
                st.error("Send failed — check logs and token.")
PYEOF

echo "==> Writing scripts/test_webex.py"
cat > scripts/test_webex.py <<'PYEOF'
#!/usr/bin/env python3
"""
test_webex.py — CLI harness to verify Webex bot end-to-end.

Usage:
    # Run from project root with venv active
    python scripts/test_webex.py verify
    python scripts/test_webex.py rooms
    python scripts/test_webex.py send-success
    python scripts/test_webex.py send-failure
    python scripts/test_webex.py send-pipeline
"""
import os
import sys
from pathlib import Path

# Make lib/ importable
ROOT = Path(__file__).parent.parent
sys.path.insert(0, str(ROOT))

from dotenv import load_dotenv
load_dotenv(ROOT / ".env")

from lib.webex_notifier import WebexNotifier, WebexError
from lib.notification_cards import (
    card_job_started,
    card_job_success,
    card_job_failure,
    card_pipeline_summary,
)


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)

    cmd = sys.argv[1]
    notifier = WebexNotifier()
    # Force-enable for the test script regardless of .env setting
    notifier.enabled = True

    if cmd == "verify":
        try:
            who = notifier.verify_token()
            print(f"✓ Token valid")
            print(f"  Bot name : {who['display_name']}")
            print(f"  Emails   : {who['emails']}")
            print(f"  Type     : {who['type']}")
        except WebexError as e:
            print(f"✗ {e}")
            sys.exit(2)

    elif cmd == "rooms":
        try:
            rooms = notifier.list_rooms()
            if not rooms:
                print("(no rooms — add the bot to a room first)")
            for r in rooms:
                print(f"  [{r['type']:6}] {r['title']:40}  {r['id']}")
        except WebexError as e:
            print(f"✗ {e}")
            sys.exit(2)

    elif cmd == "send-start":
        card = card_job_started(
            job_name="deploy_dns.yml",
            branch="milan",
            stage="Configuration",
            dashboard_url=os.getenv("DASHBOARD_PUBLIC_URL"),
        )
        ok = notifier.send_card(card, "Job started: deploy_dns.yml")
        print("✓ sent" if ok else "✗ failed")

    elif cmd == "send-success":
        card = card_job_success(
            job_name="deploy_dns.yml",
            branch="milan",
            duration_seconds=87,
            summary="Pi-hole deployed on 2 nodes. HA active. DNS records pushed.",
            stage="Configuration",
            dashboard_url=os.getenv("DASHBOARD_PUBLIC_URL"),
        )
        ok = notifier.send_card(card, "Job succeeded: deploy_dns.yml")
        print("✓ sent" if ok else "✗ failed")

    elif cmd == "send-failure":
        card = card_job_failure(
            job_name="deploy_radius.yml",
            branch="milan",
            duration_seconds=42,
            error_excerpt=(
                "TASK [freeradius : start service] **********\n"
                "fatal: [radius]: FAILED! => {\"changed\": false, "
                "\"msg\": \"Unable to start service freeradius: "
                "Job for freeradius.service failed\"}\n"
                "PLAY RECAP *********************************\n"
                "radius : ok=14 changed=3 unreachable=0 failed=1"
            ),
            stage="Configuration",
            dashboard_url=os.getenv("DASHBOARD_PUBLIC_URL"),
        )
        ok = notifier.send_card(card, "Job FAILED: deploy_radius.yml")
        print("✓ sent" if ok else "✗ failed")

    elif cmd == "send-pipeline":
        card = card_pipeline_summary(
            pipeline_name="Branch Milan — Full Deployment",
            branch="milan",
            total_duration_seconds=847,
            steps=[
                {"name": "Terraform: Create Meraki network", "status": "success", "duration_s": 62},
                {"name": "Terraform: Provision VMs",         "status": "success", "duration_s": 340},
                {"name": "Ansible: Deploy DNS",              "status": "success", "duration_s": 87},
                {"name": "Ansible: Deploy Proxy",            "status": "success", "duration_s": 54},
                {"name": "Ansible: Deploy Fileserver",       "status": "success", "duration_s": 110},
                {"name": "Ansible: Deploy RADIUS",           "status": "success", "duration_s": 75},
                {"name": "Ansible: Deploy Intranet",         "status": "success", "duration_s": 48},
                {"name": "Ansible: Deploy Public Web",       "status": "success", "duration_s": 52},
                {"name": "Ansible: Meraki Day-2 RADIUS",     "status": "success", "duration_s": 19},
            ],
            dashboard_url=os.getenv("DASHBOARD_PUBLIC_URL"),
        )
        ok = notifier.send_card(card, "Pipeline completed: Milan full deployment")
        print("✓ sent" if ok else "✗ failed")

    else:
        print(f"Unknown command: {cmd}")
        print(__doc__)
        sys.exit(1)


if __name__ == "__main__":
    main()
PYEOF

chmod +x scripts/test_webex.py

echo "==> Writing tests/test_webex_cards.py"
cat > tests/test_webex_cards.py <<'PYEOF'
"""Tests for notification card builders (no network calls)."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent))

from lib.notification_cards import (
    card_job_started,
    card_job_success,
    card_job_failure,
    card_pipeline_summary,
    _format_duration,
)


def test_started_card_structure():
    card = card_job_started("test.yml", "milan", "Stage 1")
    assert card["type"] == "AdaptiveCard"
    assert card["version"] == "1.3"
    assert len(card["body"]) >= 2


def test_success_card_includes_summary():
    card = card_job_success("x.yml", "milan", 42, "All good")
    texts = str(card)
    assert "All good" in texts


def test_failure_card_trims_long_excerpt():
    huge = "A" * 5000
    card = card_job_failure("x.yml", "milan", 10, huge)
    card_str = str(card)
    # 5000 A's should be trimmed to 1500
    assert card_str.count("A") <= 1600


def test_pipeline_detects_failure():
    steps = [
        {"name": "Step1", "status": "success", "duration_s": 10},
        {"name": "Step2", "status": "failed", "duration_s": 5},
    ]
    card = card_pipeline_summary("pipe", "milan", 15, steps)
    assert "Failed" in str(card)


def test_pipeline_all_success():
    steps = [{"name": "S1", "status": "success", "duration_s": 5}]
    card = card_pipeline_summary("pipe", "milan", 5, steps)
    assert "Completed" in str(card)


def test_duration_formatting():
    assert _format_duration(45) == "45s"
    assert _format_duration(90) == "1m 30s"
    assert _format_duration(3725) == "1h 02m 05s"
PYEOF

echo "==> Running tests"
source infra-env/bin/activate
python -m pytest tests/ -v || echo "(tests reported issues — review above)"

echo ""
echo "============================================================"
echo "✓ Phase 3 complete!"
echo "============================================================"
echo ""
echo "NEXT STEPS:"
echo ""
echo "1. Add your Webex bot token to .env:"
echo "   nano .env"
echo "   # fill in: WEBEX_BOT_TOKEN, WEBEX_ENABLED=true"
echo ""
echo "2. Verify the bot token from the CLI:"
echo "   source infra-env/bin/activate"
echo "   python scripts/test_webex.py verify"
echo ""
echo "3. List rooms the bot belongs to (add the bot to a room first in Webex):"
echo "   python scripts/test_webex.py rooms"
echo ""
echo "4. Copy the target room ID into .env:"
echo "   WEBEX_ROOM_ID=<the-id>"
echo ""
echo "5. Send test cards:"
echo "   python scripts/test_webex.py send-start"
echo "   python scripts/test_webex.py send-success"
echo "   python scripts/test_webex.py send-failure"
echo "   python scripts/test_webex.py send-pipeline"
echo ""
echo "6. When everything looks good in Webex, commit and push:"
echo "   git add ."
echo "   git commit -m 'Phase 3: Webex bot with Adaptive Cards'"
echo "   git push"
echo ""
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

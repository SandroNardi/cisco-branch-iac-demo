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

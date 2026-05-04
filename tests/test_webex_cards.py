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

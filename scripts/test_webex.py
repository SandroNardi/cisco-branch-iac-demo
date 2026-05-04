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

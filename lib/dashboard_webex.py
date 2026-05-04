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

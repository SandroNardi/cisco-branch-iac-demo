"""
dashboard_branches.py — Streamlit tab for browsing/managing branches.
"""
from pathlib import Path
import streamlit as st

from lib.branch_loader import (
    load_branch, list_branches, branch_has_secrets, BranchLoadError
)

BRANCHES_DIR = Path(__file__).parent.parent / "branches"


def render_branches_tab():
    st.header("🏢 Branches")
    st.caption("Define, review, and select branch locations for deployment.")

    names = list_branches(BRANCHES_DIR)
    if not names:
        st.warning("No branches defined yet. Copy `_template.yml` to get started.")
        return

    cols = st.columns([2, 1])
    with cols[0]:
        selected = st.selectbox(
            "Select a branch", names, key="selected_branch",
            format_func=lambda n: f"{n}  {'🔐' if branch_has_secrets(n, BRANCHES_DIR) else '⚠️'}"
        )
    with cols[1]:
        st.caption("🔐 = secrets configured  ⚠️ = secrets missing")

    if not selected:
        return

    st.session_state["active_branch"] = selected

    try:
        branch = load_branch(selected, BRANCHES_DIR)
    except BranchLoadError as e:
        st.error(f"❌ Branch validation failed:\n\n{e}")
        return

    st.success(f"✓ Branch `{selected}` loaded and validated")

    c1, c2, c3 = st.columns(3)
    c1.metric("Display Name", branch.metadata.display_name)
    c2.metric("Location", branch.metadata.location)
    c3.metric("Supernet", branch.network.supernet)

    c1, c2, c3 = st.columns(3)
    c1.metric("VLANs", len(branch.network.vlans))
    c2.metric("SSIDs", len(branch.wireless.ssids))
    c3.metric(
        "Public Exposure",
        "Enabled" if branch.public_exposure.enabled else "Disabled"
    )

    with st.expander("🌐 Network & VLANs", expanded=False):
        for name, vlan in branch.network.vlans.items():
            st.write(f"**{name}** (VLAN {vlan.id}) — `{vlan.subnet}` — MX `{vlan.appliance_ip}`")

    with st.expander("📡 Wireless SSIDs"):
        for ssid in branch.wireless.ssids:
            st.write(f"**{ssid.name}** — VLAN {ssid.vlan_id} — auth: `{ssid.auth_mode}`")

    with st.expander("🖥️ Services"):
        for svc_name in ["dns_primary", "dns_secondary", "proxy", "fileserver",
                         "radius", "intranet", "web_public"]:
            svc = getattr(branch.services, svc_name)
            status = "✅" if svc.enabled else "⬜"
            st.write(f"{status} **{svc_name}** — `{svc.ip}` on VLAN `{svc.vlan}`")

    with st.expander("📄 Raw YAML"):
        main_file = BRANCHES_DIR / f"{selected}.yml"
        st.code(main_file.read_text(), language="yaml")

    if not branch_has_secrets(selected, BRANCHES_DIR):
        st.warning(
            f"⚠️ `{selected}.secrets.yml` is missing — Terraform operations that "
            f"require device serials or hub network ID will fail. "
            f"Copy `{selected}.secrets.example.yml` to `{selected}.secrets.yml` and fill in values."
        )

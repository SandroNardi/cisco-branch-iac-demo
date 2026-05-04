# Cisco Branch IaC Demo

> Provision, configure, and decommission a complete Cisco Meraki branch office —
> network, wireless, VPN, and supporting services — with one click.

![License](https://img.shields.io/badge/license-MIT-blue)
![IaC](https://img.shields.io/badge/IaC-Terraform%20%2B%20Ansible-purple)
![Meraki](https://img.shields.io/badge/Meraki-OAuth%202.0-green)

## What This Demonstrates

A fully automated pipeline that creates a new branch office in Cisco Meraki —
complete with VLANs, wireless SSIDs, AutoVPN spoke attachment, and a full stack
of supporting services (DNS, RADIUS, file server, intranet, public web) — then
configures it end-to-end. Destroy and recreate in different locations on demand.

**Target audience:** Cisco customers and partners evaluating Meraki automation.

## Stack

| Layer | Technology |
|---|---|
| Orchestration | Python / Streamlit dashboard |
| Infrastructure | Terraform (Proxmox + Meraki providers) |
| Configuration | Ansible |
| Network | Cisco Meraki (MX + MR) |
| Notifications | Webex Bot (Adaptive Cards) |
| TLS | Let's Encrypt wildcard (IONOS DNS-01) |

## Quick Start

```bash
git clone https://github.com/<you>/cisco-branch-iac-demo.git
cd cisco-branch-iac-demo
./scripts/install.sh
cp .env.example .env && chmod 600 .env     # fill in credentials
sudo systemctl enable --now branch-office-dashboard
```

Open `https://<controller-ip>:8501`.

## Demo Flow

1. **Branches tab** → Select `milan` or create a new branch
2. **Terraform tab** → Provision Branch → creates Meraki network + Proxmox VMs
3. **Ansible tab** → Configure Services → deploys DNS, RADIUS, web servers
4. **Ansible tab** → Apply Day-2 Meraki → pushes RADIUS/DNS/NAT config live
5. Browse `www.bitpath.it` from the internet → traffic hits the branch DMZ
6. **Terraform tab** → Destroy Branch → tears everything down

## License

MIT — see [LICENSE](LICENSE).

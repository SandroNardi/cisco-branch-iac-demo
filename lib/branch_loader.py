"""
branch_loader.py — Load, validate, merge branch YAML definitions.
Supports external (off-branch) VLANs for central services architecture.
"""
from __future__ import annotations

import ipaddress
from pathlib import Path
from typing import Literal, Optional

import yaml
from pydantic import BaseModel, Field, field_validator, model_validator


class Metadata(BaseModel):
    name: str = Field(..., pattern=r"^[a-z][a-z0-9_-]*$")
    display_name: str
    location: str
    timezone: str
    owner: str


class VLAN(BaseModel):
    id: int = Field(..., ge=1, le=4094)
    subnet: str
    appliance_ip: str
    dhcp_enabled: bool = True
    dns_mode: Literal["upstream", "google_dns", "custom"] = "upstream"
    dns_custom_servers: list[str] = []
    # If True, this VLAN is NOT created in the branch Meraki network.
    # It exists elsewhere (e.g., HQ) and is reached via AutoVPN.
    external: bool = False

    @field_validator("subnet")
    @classmethod
    def _check_subnet(cls, v: str) -> str:
        ipaddress.IPv4Network(v, strict=True)
        return v

    @field_validator("appliance_ip")
    @classmethod
    def _check_ip(cls, v: str) -> str:
        ipaddress.IPv4Address(v)
        return v

    @field_validator("dns_custom_servers")
    @classmethod
    def _check_dns_servers(cls, v: list[str]) -> list[str]:
        for ip in v:
            ipaddress.IPv4Address(ip)
        return v

    @model_validator(mode="after")
    def _custom_requires_servers(self):
        if self.dns_mode == "custom" and not self.dns_custom_servers:
            raise ValueError(
                f"VLAN with dns_mode='custom' must provide dns_custom_servers"
            )
        return self


class Network(BaseModel):
    supernet: str
    vlans: dict[str, VLAN]

    @field_validator("supernet")
    @classmethod
    def _check_supernet(cls, v: str) -> str:
        ipaddress.IPv4Network(v, strict=True)
        return v

    @model_validator(mode="after")
    def _local_vlans_in_supernet(self):
        """Only LOCAL (non-external) VLANs must fit inside the supernet.
        External VLANs (HQ subnets) can be anywhere."""
        super_net = ipaddress.IPv4Network(self.supernet)
        for name, vlan in self.vlans.items():
            if vlan.external:
                continue  # skip supernet check for external VLANs
            vlan_net = ipaddress.IPv4Network(vlan.subnet)
            if not vlan_net.subnet_of(super_net):
                raise ValueError(
                    f"Local VLAN '{name}' subnet {vlan.subnet} is not within supernet {self.supernet}"
                )
        return self


class SSID(BaseModel):
    number: int = Field(..., ge=0, le=14)
    name: str = Field(..., max_length=32)
    enabled: bool = True
    auth_mode: Literal["open", "psk", "8021x-radius"] = "open"
    vlan_id: int
    visible: bool = True


class Wireless(BaseModel):
    ssids: list[SSID] = []


class AutoVPN(BaseModel):
    mode: Literal["spoke", "hub", "none"] = "spoke"
    subnets_to_advertise: list[str] = []

    @field_validator("subnets_to_advertise")
    @classmethod
    def _check_subnets(cls, v: list[str]) -> list[str]:
        for cidr in v:
            ipaddress.IPv4Network(cidr, strict=True)
        return v


class Proxmox(BaseModel):
    vmid_base: int = Field(..., ge=100, le=999900)
    storage: str
    bridge: str
    vlan_tag: int = Field(..., ge=1, le=4094)


class Service(BaseModel):
    enabled: bool = True
    ip: str
    vlan: str

    @field_validator("ip")
    @classmethod
    def _check_ip(cls, v: str) -> str:
        ipaddress.IPv4Address(v)
        return v


class Services(BaseModel):
    dns_primary: Service
    dns_secondary: Service
    radius: Service
    intranet: Service


class PublicExposure(BaseModel):
    enabled: bool = False
    public_hostname: str


class FirewallPolicy(BaseModel):
    template: Literal["standard_branch", "strict", "open"] = "standard_branch"
    custom_rules: list = []




class MxPort(BaseModel):
    number: int = Field(..., ge=1, le=24)
    enabled: bool = True
    type: Literal["access", "trunk"] = "trunk"
    native_vlan: int = Field(1, ge=1, le=4094)
    allowed_vlans: str = "all"
    drop_untagged_traffic: bool = False
    access_policy: Optional[str] = None

class MerakiConfig(BaseModel):
    network_name: str
    network_tags: list[str] = []
    product_types: list[str]
    device_serials: dict[str, Optional[str]] = {"mx": None, "mr": None}
    hub_network_id: Optional[str] = None


class Credentials(BaseModel):
    radius_client_secret: Optional[str] = None
    radius_user_password: Optional[str] = None


class Branch(BaseModel):
    metadata: Metadata
    meraki: MerakiConfig
    network: Network
    wireless: Wireless
    auto_vpn: AutoVPN
    proxmox: Proxmox
    services: Services
    public_exposure: PublicExposure
    firewall_policy: FirewallPolicy
    credentials: Credentials = Credentials()
    mx_ports: list[MxPort] = []

    @model_validator(mode="after")
    def _cross_checks(self):
        vlan_ids = {v.id for v in self.network.vlans.values()}
        for ssid in self.wireless.ssids:
            if ssid.vlan_id not in vlan_ids:
                raise ValueError(
                    f"SSID '{ssid.name}' references VLAN {ssid.vlan_id} which is not defined"
                )
            # SSIDs cannot target external VLANs
            target = next((v for v in self.network.vlans.values() if v.id == ssid.vlan_id), None)
            if target and target.external:
                raise ValueError(
                    f"SSID '{ssid.name}' cannot target external VLAN {ssid.vlan_id}"
                )
        for svc_name in ["dns_primary", "dns_secondary", "radius", "intranet"]:
            svc = getattr(self.services, svc_name)
            if svc.vlan not in self.network.vlans:
                raise ValueError(
                    f"Service '{svc_name}' references unknown VLAN '{svc.vlan}'"
                )
            vlan_net = ipaddress.IPv4Network(self.network.vlans[svc.vlan].subnet)
            if ipaddress.IPv4Address(svc.ip) not in vlan_net:
                raise ValueError(
                    f"Service '{svc_name}' IP {svc.ip} is not inside VLAN '{svc.vlan}' "
                    f"subnet {vlan_net}"
                )
        return self


class BranchLoadError(Exception):
    pass


def _deep_merge(base: dict, overlay: dict) -> dict:
    out = dict(base)
    for k, v in overlay.items():
        if k in out and isinstance(out[k], dict) and isinstance(v, dict):
            out[k] = _deep_merge(out[k], v)
        else:
            out[k] = v
    return out


def load_branch(name: str, branches_dir: Path) -> Branch:
    main_path = branches_dir / f"{name}.yml"
    secrets_path = branches_dir / f"{name}.secrets.yml"
    if not main_path.exists():
        raise BranchLoadError(f"Branch file not found: {main_path}")
    with main_path.open() as f:
        data = yaml.safe_load(f) or {}
    if secrets_path.exists():
        with secrets_path.open() as f:
            secrets = yaml.safe_load(f) or {}
        data = _deep_merge(data, secrets)
    try:
        return Branch(**data)
    except Exception as e:
        raise BranchLoadError(f"Validation failed for branch '{name}': {e}") from e


def list_branches(branches_dir: Path) -> list[str]:
    return sorted(
        p.stem
        for p in branches_dir.glob("*.yml")
        if not p.stem.startswith("_")
        and not p.stem.endswith(".secrets")
        and not p.stem.endswith(".secrets.example")
    )


def branch_has_secrets(name: str, branches_dir: Path) -> bool:
    return (branches_dir / f"{name}.secrets.yml").exists()

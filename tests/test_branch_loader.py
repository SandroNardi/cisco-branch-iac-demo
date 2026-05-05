"""Unit tests for branch_loader (central services schema)."""
import sys
from pathlib import Path
import pytest

sys.path.insert(0, str(Path(__file__).parent.parent))
from lib.branch_loader import load_branch, list_branches, BranchLoadError

BRANCHES_DIR = Path(__file__).parent.parent / "branches"


def test_list_branches():
    names = list_branches(BRANCHES_DIR)
    assert "milan" in names
    assert "london" in names


def test_milan_loads():
    branch = load_branch("milan", BRANCHES_DIR)
    assert branch.metadata.name == "milan"
    assert branch.network.supernet == "10.21.0.0/16"


def test_milan_services_on_external_vlan():
    branch = load_branch("milan", BRANCHES_DIR)
    # Services live on external VLAN 50 (HQ)
    assert branch.services.dns_primary.ip == "10.250.50.10"
    assert branch.services.dns_secondary.ip == "10.250.50.11"
    assert branch.services.radius.ip == "10.250.50.40"
    assert branch.services.intranet.ip == "10.250.50.50"
    assert branch.services.dns_primary.vlan == "servers"


def test_servers_vlan_is_external():
    branch = load_branch("milan", BRANCHES_DIR)
    assert branch.network.vlans["servers"].external is True
    assert branch.network.vlans["corporate"].external is False
    assert branch.network.vlans["guest"].external is False


def test_corporate_vlan_uses_custom_dns():
    branch = load_branch("milan", BRANCHES_DIR)
    corp = branch.network.vlans["corporate"]
    assert corp.dns_mode == "custom"
    assert "10.250.50.10" in corp.dns_custom_servers
    assert "10.250.50.11" in corp.dns_custom_servers


def test_autovpn_advertises_only_local():
    branch = load_branch("milan", BRANCHES_DIR)
    # Servers VLAN is NOT advertised — hub owns that
    assert "10.250.50.0/24" not in branch.auto_vpn.subnets_to_advertise
    assert "10.21.10.0/24" in branch.auto_vpn.subnets_to_advertise


def test_proxmox_vlan_tag_is_50():
    branch = load_branch("milan", BRANCHES_DIR)
    assert branch.proxmox.vlan_tag == 50


def test_external_vlan_outside_supernet_ok():
    """External VLANs are allowed to be outside the branch supernet."""
    branch = load_branch("milan", BRANCHES_DIR)
    # servers (10.250.50.0/24) is outside supernet (10.21.0.0/16) — should pass
    assert branch.network.vlans["servers"].subnet == "10.250.50.0/24"


def test_missing_branch_raises():
    with pytest.raises(BranchLoadError):
        load_branch("nonexistent", BRANCHES_DIR)


def test_mx_ports_present():
    from lib.branch_loader import load_branch
    from pathlib import Path
    branch = load_branch("milan", Path(__file__).parent.parent / "branches")
    assert len(branch.mx_ports) >= 1
    port5 = next(p for p in branch.mx_ports if p.number == 5)
    assert port5.type == "trunk"
    assert port5.native_vlan == 1
    assert port5.allowed_vlans == "all"

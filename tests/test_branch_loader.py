"""Unit tests for branch_loader."""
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
    assert "_template" not in names
    assert "_schema" not in names


def test_milan_loads_without_secrets():
    branch = load_branch("milan", BRANCHES_DIR)
    assert branch.metadata.name == "milan"
    assert branch.network.supernet == "10.21.0.0/16"
    assert branch.services.dns_primary.ip == "10.21.30.10"


def test_london_loads_without_secrets():
    branch = load_branch("london", BRANCHES_DIR)
    assert branch.metadata.name == "london"
    assert branch.network.supernet == "10.22.0.0/16"


def test_missing_branch_raises():
    with pytest.raises(BranchLoadError):
        load_branch("nonexistent", BRANCHES_DIR)
